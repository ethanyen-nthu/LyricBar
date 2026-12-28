// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import CoreAudio
import Foundation

/// One place the Mac can play sound: its speakers, a pair of AirPods, a Bluetooth speaker, a display.
struct OutputDevice: Identifiable, Equatable {
    let id: AudioObjectID
    /// The identifier that stays the same when the device is disconnected and connected again.
    let uid: String
    let name: String
    let transport: String
}

/// The Mac's output devices, and switching between them, which is the same as picking one in the Mac's Sound menu.
enum OutputDevices {
    /// Every device that can play sound, in the order the Mac lists them. LyricBar's own private device is left out.
    static func all() -> [OutputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        var out: [OutputDevice] = []
        for id in ids where outputChannels(id) >= 2 {
            guard let uid = text(id, kAudioDevicePropertyDeviceUID), let name = text(id, kAudioObjectPropertyName),
                  !name.hasPrefix("LyricBar") else { continue }
            out.append(OutputDevice(id: id, uid: uid, name: name, transport: transport(id)))
        }
        return out
    }

    /// Makes a device the one the Mac plays on. The sound effects follow by themselves (`SoundEffects.hardwareChanged`).
    @discardableResult
    @MainActor
    static func use(_ device: OutputDevice) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = device.id
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &id
        )
        EventLog.shared.note("sound output: \(status == noErr ? "switched to" : "could not switch to (\(status))") \(device.name)")
        return status == noErr
    }

    /// How many samples a second a device is playing at. Bluetooth headphones drop to 24,000 or less while an app uses
    /// their microphone.
    static func sampleRate(_ device: AudioObjectID) -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate = 0.0
        var size = UInt32(MemoryLayout<Double>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr ? rate : 0
    }

    /// How many channels a device can play.
    private static func outputChannels(_ device: AudioObjectID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func transport(_ device: AudioObjectID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var kind: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &kind) == noErr else { return "" }
        switch kind {
        case kAudioDeviceTransportTypeBuiltIn: return "built in"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeAggregate: return "aggregate"
        case kAudioDeviceTransportTypeVirtual: return "virtual"
        default: return ""
        }
    }

    /// Whether a device is the Mac's own speakers, and not headphones in its socket.
    static func isOwnSpeaker(_ device: AudioObjectID) -> Bool {
        guard transport(device) == "built in" else { return false }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain
        )
        var stream = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        // Only the first stream is asked for, and a device with more of them still answers with that one.
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &stream) == noErr else { return true }
        address = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyTerminalType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var kind: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(stream, &address, 0, nil, &size, &kind) == noErr else { return true }
        return kind != kAudioStreamTerminalTypeHeadphones && kind != kAudioStreamTerminalTypeLine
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

/// The list the Sound page shows, kept up to date as devices come and go (AirPods taken out of their case,
/// a Bluetooth speaker switched off).
@MainActor
final class OutputDeviceList: ObservableObject {
    static let shared = OutputDeviceList()

    @Published private(set) var devices: [OutputDevice] = OutputDevices.all()
    /// The device the Mac is playing on.
    @Published private(set) var current: AudioObjectID? = DefaultOutput.device()

    private var listeners: [(address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []

    func start() {
        guard listeners.isEmpty else { return refresh() }
        for selector in [kAudioHardwarePropertyDevices, DefaultOutput.watchedSelector] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor in self?.refresh() }
            }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block) == noErr {
                listeners.append((address, block))
            }
        }
        refresh()
    }

    func refresh() {
        let now = OutputDevices.all()
        if now != devices { devices = now }
        let playing = DefaultOutput.device()
        if playing != current { current = playing }
    }
}
