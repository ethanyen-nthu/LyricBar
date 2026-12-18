// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import CoreAudio
import Foundation

/// One line about where the Mac's sound is going, for "Copy diagnostics" and for the moment the sound
/// effects are switched off. Sound that arrives late (a lag between what is seen and what is heard)
/// depends mostly on the output: Bluetooth adds a lot, and a big buffer adds more. This only reads.
enum AudioOutputReport {
    static func line() -> String {
        guard let device = defaultOutput() else { return "Sound output: could not be read" }
        let name = text(device, kAudioObjectPropertyName) ?? "unknown"
        let rate: Double? = number(device, kAudioDevicePropertyNominalSampleRate, scope: kAudioObjectPropertyScopeGlobal)
        let buffer: UInt32? = number(device, kAudioDevicePropertyBufferFrameSize, scope: kAudioObjectPropertyScopeGlobal)
        let latency: UInt32? = number(device, kAudioDevicePropertyLatency, scope: kAudioObjectPropertyScopeOutput)
        let safety: UInt32? = number(device, kAudioDevicePropertySafetyOffset, scope: kAudioObjectPropertyScopeOutput)
        let kind: UInt32? = number(device, kAudioDevicePropertyTransportType, scope: kAudioObjectPropertyScopeGlobal)

        var parts = [name, transportName(kind)]
        if let rate { parts.append(String(format: "%.0f Hz", rate)) }
        if let buffer { parts.append("buffer \(buffer) frames") }
        if let rate, rate > 0 {
            let frames = Double((latency ?? 0) + (safety ?? 0) + (buffer ?? 0))
            parts.append(String(format: "about %.0f ms from the app to the speaker", frames / rate * 1000))
        }
        return "Sound output: " + parts.joined(separator: ", ")
    }

    private static func transportName(_ kind: UInt32?) -> String {
        guard let kind else { return "type unknown" }
        switch kind {
        case kAudioDeviceTransportTypeBuiltIn: return "built in"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeVirtual: return "virtual device"
        case kAudioDeviceTransportTypeAggregate: return "aggregate device"
        default: return "other"
        }
    }

    private static func defaultOutput() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func number<T: Numeric>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: T = 0
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func text(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
