// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AudioToolbox
import CoreAudio
import Foundation

/// Listens to what the Mac is playing, only so that bars can be drawn to it. It never records to
/// disk, never sends anything anywhere, and never changes the sound: the tap is a plain copy, not
/// a mute. macOS asks the person for "System Audio Recording" the first time it starts.
///
/// Uses Core Audio taps, which exist from macOS 14.2.
@available(macOS 14.2, *)
final class SystemAudioTap {
    enum Failure: Error, CustomStringConvertible {
        case step(String, OSStatus)
        case format(String)

        var description: String {
            switch self {
            case .step(let what, let status): return "\(what) failed (\(status))"
            case .format(let what): return what
            }
        }
    }

    private let lock = NSLock()
    private var ring = [Float](repeating: 0, count: 8192)
    private var head = 0
    private var loudFrames: Int64 = 0
    private(set) var sampleRate = 48_000.0

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var channels = 2
    private var interleaved = true
    private let queue = DispatchQueue(label: "lyricbar.audio-tap", qos: .userInteractive)
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private(set) var isRunning = false
    /// Where each stretch of sound goes as it arrives, mixed down to one channel. Called on the
    /// audio thread, so it must be quick and must not touch the main actor.
    private var sink: (@Sendable ([Float]) -> Void)?

    /// Sends every stretch of sound that arrives from now on to `sink`; nil stops it.
    func setSink(_ sink: (@Sendable ([Float]) -> Void)?) {
        lock.lock(); defer { lock.unlock() }
        self.sink = sink
    }

    /// How many samples so far were louder than silence: zero for a long while with music playing
    /// means macOS is not letting this app hear anything.
    var audibleSamples: Int64 {
        lock.lock(); defer { lock.unlock() }
        return loudFrames
    }

    // MARK: Start and stop

    /// `withoutLyricBar`: only the other apps, not what LyricBar itself plays (its changed copy of their sound).
    func start(withoutLyricBar: Bool = false) throws {
        guard !isRunning else { return }
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: withoutLyricBar ? Self.ownProcess() : [])
        description.name = "LyricBar sound bars"
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        description.isPrivate = true

        var status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr else { throw Failure.step("creating the tap", status) }
        do {
            let output = try Self.defaultOutputDevice()
            let uid = try Self.deviceUID(output)
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "LyricBar sound bars",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: uid,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                ]],
            ]
            status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID)
            guard status == noErr else { throw Failure.step("creating the listening device", status) }

            try readFormat()

            status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, input, _, _, _ in
                self?.heard(input)
            }
            guard status == noErr, procID != nil else { throw Failure.step("setting up the listener", status) }
            status = AudioDeviceStart(aggregateID, procID)
            guard status == noErr else { throw Failure.step("starting the listener", status) }
        } catch {
            stop()
            throw error
        }
        isRunning = true
        watchOutputDevice()
    }

    func stop() {
        isRunning = false
        unwatchOutputDevice()
        if let procID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    deinit { stop() }

    // MARK: Reading what was heard

    /// The most recent samples, oldest first, mixed down to one channel.
    func latest(_ count: Int = 2048) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        let n = min(count, ring.count)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n { out[i] = ring[(head - n + i + ring.count * 2) % ring.count] }
        return out
    }

    private func heard(_ input: UnsafePointer<AudioBufferList>) {
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        var mono: [Float] = []
        if interleaved, let buffer = list.first, let data = buffer.mData, channels > 0 {
            let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            let samples = data.assumingMemoryBound(to: Float.self)
            mono.reserveCapacity(frames)
            for f in 0..<frames {
                var sum: Float = 0
                for c in 0..<channels { sum += samples[f * channels + c] }
                mono.append(sum / Float(channels))
            }
        } else if !interleaved, list.count > 0, let first = list.first, first.mData != nil {
            let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            mono = [Float](repeating: 0, count: frames)
            var used: Float = 0
            for buffer in list {
                guard let data = buffer.mData, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size >= frames else { continue }
                let samples = data.assumingMemoryBound(to: Float.self)
                for f in 0..<frames { mono[f] += samples[f] }
                used += 1
            }
            if used > 1 { for f in 0..<frames { mono[f] /= used } }
        }
        guard !mono.isEmpty else { return }
        lock.lock()
        for value in mono {
            ring[head] = value
            head = (head + 1) % ring.count
            if abs(value) > 0.0005 { loudFrames += 1 }
        }
        let forward = sink
        lock.unlock()
        forward?(mono)
    }

    private func readFormat() throws {
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format)
        guard status == noErr else { throw Failure.step("reading the sound format", status) }
        guard format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32
        else { throw Failure.format("the sound is not 32-bit float") }
        channels = max(1, Int(format.mChannelsPerFrame))
        interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        sampleRate = format.mSampleRate > 0 ? format.mSampleRate : 48_000
    }

    // MARK: When the output device changes

    /// Headphones plugged in, a speaker chosen: the tap was made against the old device, so it is
    /// made again against the new one.
    var onOutputChange: (() -> Void)?

    private func watchOutputDevice() {
        var address = AudioObjectPropertyAddress(
            mSelector: DefaultOutput.watchedSelector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onOutputChange?() }
        deviceListener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
    }

    private func unwatchOutputDevice() {
        guard let block = deviceListener else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: DefaultOutput.watchedSelector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
        deviceListener = nil
    }

    // MARK: Devices

    private static func ownProcess() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid = getpid()
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object
        )
        return status == noErr && object != kAudioObjectUnknown ? [object] : []
    }

    private static func defaultOutputDevice() throws -> AudioDeviceID {
        guard let device = DefaultOutput.device() else { throw Failure.step("finding the output device", OSStatus(kAudioHardwareBadDeviceError)) }
        return device
    }

    private static func deviceUID(_ device: AudioDeviceID) throws -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &uid) {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let uid else { throw Failure.step("reading the output device's name", status) }
        return uid.takeRetainedValue() as String
    }
}
