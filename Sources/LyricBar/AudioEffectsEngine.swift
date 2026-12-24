// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AudioToolbox
import CoreAudio
import Darwin
import Foundation
import LyricBarCore

/// Takes the sound of the other apps, changes it (equalizer, 8D) and plays it in their place.
///
/// How: a Core Audio tap on the other apps that is set to mute them while it is listening, and a
/// private device made of that tap and the Mac's output. LyricBar's own render callback reads what
/// the tap hears, runs it through `AudioEffectsProcessor` and writes it to the output. The tap lives
/// only as long as this object does, and macOS removes it if LyricBar quits or crashes, which gives
/// the sound back to the apps at once. LyricBar's own process is never tapped, so nothing is
/// heard twice. macOS 14.2 and later.
@available(macOS 14.2, *)
final class AudioEffectsEngine {
    enum Failure: Error, CustomStringConvertible {
        case step(String, OSStatus)
        case message(String)
        /// Nothing is making sound yet; not an error, try again when something is.
        case waiting

        var description: String {
            switch self {
            case .step(let what, let status): return "\(what) failed (\(status))"
            case .message(let text): return text
            case .waiting: return "no app is making sound yet"
            }
        }
    }

    private(set) var processor: AudioEffectsProcessor
    private(set) var isRunning = false
    /// What the device looked like when it started, for the diagnostics.
    private(set) var layout = ""
    /// The apps whose sound is being changed.
    private(set) var included = Set<AudioObjectID>()
    private var startedOn = AudioDeviceID(kAudioObjectUnknown)

    private let statsLock = NSLock()
    private var callbacks: Int64 = 0
    private var audible: Int64 = 0
    private var meter = LevelMeter()
    private var matchSeen = 0.0
    /// The music as it comes in, one channel, kept for a moment for whoever works out its key.
    private var heard: [Float] = []
    private var heardCount = 0
    private var keepsHeard = false

    /// The sound since this was last asked, before the effects, while `on`. It is mixed to one channel.
    func takeHeard(_ on: Bool) -> [Float] {
        statsLock.lock(); defer { statsLock.unlock() }
        // Room for three seconds, made here so that the audio thread never has to.
        if on && heard.isEmpty { heard = [Float](repeating: 0, count: Int(processor.sampleRate * 3)) }
        keepsHeard = on
        defer { heardCount = 0 }
        return heardCount > 0 ? Array(heard[0..<heardCount]) : []
    }

    /// The same for the two that line lyrics up (speech recognition, and the one that follows the singing), each of
    /// which reads at its own pace.
    private struct Kept {
        var samples: [Float] = []
        var count = 0
        var on = false
    }
    private var kept = [Kept(), Kept()]

    /// The sound since this was last asked, before the effects, while `on`, for lining the lyrics up by ear.
    func takeForListening(_ on: Bool, slot: Int) -> [Float] {
        statsLock.lock(); defer { statsLock.unlock() }
        if on && kept[slot].samples.isEmpty { kept[slot].samples = [Float](repeating: 0, count: Int(processor.sampleRate * 2)) }
        let out = kept[slot].on && kept[slot].count > 0 ? Array(kept[slot].samples[0..<kept[slot].count]) : []
        kept[slot].on = on
        kept[slot].count = 0
        return out
    }

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var tapChannels = 2
    private var tapInterleaved = true
    private let queue = DispatchQueue(label: "lyricbar.audio-effects", qos: .userInteractive)

    private let scratchFrames = 16_384
    private let scratch: UnsafeMutablePointer<Float>

    /// Heard from the audio thread: how many times it ran, and how many samples were louder than silence.
    /// How loud the music was going in and coming out since this was last asked (nil when too little
    /// was heard to say), and how many decibels the volume match was giving back.
    func takeLevel() -> (reading: LevelMeter.Reading?, giving: Double) {
        statsLock.lock(); defer { statsLock.unlock() }
        let reading = meter.reading(minimumSamples: 9_600)
        meter.reset()
        return (reading, matchSeen)
    }

    var counts: (callbacks: Int64, audible: Int64) {
        statsLock.lock(); defer { statsLock.unlock() }
        return (callbacks, audible)
    }

    init(settings: AudioEffectSettings) {
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: 16_384 * 2)
        buffer.initialize(repeating: 0, count: 16_384 * 2)
        scratch = buffer
        let first = AudioEffectsProcessor(sampleRate: 48_000)
        first.configure(settings)
        processor = first
    }

    deinit {
        stop()
        scratch.deallocate()
    }

    func configure(_ settings: AudioEffectSettings) {
        processor.configure(settings)
    }

    // MARK: Start and stop

    func start(settings: AudioEffectSettings) throws {
        guard !isRunning else { return }
        let output = try Self.defaultOutputDevice()
        startedOn = output
        let uid = try Self.deviceUID(output)
        processor = AudioEffectsProcessor(sampleRate: Self.nominalRate(output))
        processor.configure(settings)
        processor.fadeIn(seconds: 0.06)

        let apps = Self.otherProcesses()
        guard !apps.isEmpty else { throw Failure.waiting }

        let description = CATapDescription(stereoMixdownOfProcesses: apps)
        description.name = "LyricBar sound effects"
        description.uuid = UUID()
        description.muteBehavior = .mutedWhenTapped
        description.isPrivate = true

        var status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr else { throw Failure.step("creating the tap", status) }
        do {
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "LyricBar sound effects",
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
            guard status == noErr else { throw Failure.step("creating the device", status) }

            try readTapFormat()
            let outs = try Self.streams(aggregateID, scope: kAudioObjectPropertyScopeOutput)
            let ins = try Self.streams(aggregateID, scope: kAudioObjectPropertyScopeInput)
            layout = "in \(ins.map { String($0) }.joined(separator: "+")) ch, out \(outs.map { String($0) }.joined(separator: "+")) ch, tap \(tapChannels) ch \(tapInterleaved ? "interleaved" : "separate"), \(Int(processor.sampleRate)) Hz, \(apps.count) apps"
            guard outs.contains(where: { $0 >= 2 }) || outs.filter({ $0 == 1 }).count >= 2 else {
                throw Failure.message("the output has no stereo stream (\(layout))")
            }

            status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, inData, _, outData, _ in
                self?.render(inData, outData)
            }
            guard status == noErr, procID != nil else { throw Failure.step("setting up the render callback", status) }
            statsLock.lock(); callbacks = 0; audible = 0; meter.reset(); matchSeen = 0; statsLock.unlock()
            status = AudioDeviceStart(aggregateID, procID)
            guard status == noErr else { throw Failure.step("starting", status) }
        } catch {
            stop()
            throw error
        }
        included = Set(apps)
        isRunning = true
    }

    /// What went wrong the last time this was stopped (nil when all went well), for the diagnostics:
    /// a tap or device that macOS would not take down could keep the sound routed through here.
    private(set) var stopProblem: String?

    /// Stops, which takes the tap away and so unmutes the apps.
    func stop() {
        isRunning = false
        var problems: [String] = []
        func check(_ what: String, _ status: OSStatus) { if status != noErr { problems.append("\(what) (\(status))") } }
        if let procID, aggregateID != kAudioObjectUnknown {
            check("stopping", AudioDeviceStop(aggregateID, procID))
            check("removing the callback", AudioDeviceDestroyIOProcID(aggregateID, procID))
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown {
            check("removing the device", AudioHardwareDestroyAggregateDevice(aggregateID))
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            check("removing the tap", AudioHardwareDestroyProcessTap(tapID))
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        stopProblem = problems.isEmpty ? nil : problems.joined(separator: ", ")
    }

    // MARK: The render callback

    private func render(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>) {
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outs = UnsafeMutableAudioBufferListPointer(output)
        for buffer in outs {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }

        // Where the tap's sound is: the last stream that has its channel count (any streams of the
        // output device itself, a headset's microphone say, come before it).
        var frames = 0
        let channels = tapChannels
        if tapInterleaved {
            guard let at = ins.indices.last(where: { Int(ins[$0].mNumberChannels) == channels && ins[$0].mData != nil }) else { return }
            let buffer = ins[at]
            frames = min(Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels), scratchFrames)
            let samples = buffer.mData!.assumingMemoryBound(to: Float.self)
            if channels >= 2 {
                for f in 0..<frames {
                    scratch[f * 2] = samples[f * channels]
                    scratch[f * 2 + 1] = samples[f * channels + 1]
                }
            } else {
                for f in 0..<frames {
                    scratch[f * 2] = samples[f]
                    scratch[f * 2 + 1] = samples[f]
                }
            }
        } else {
            let base = ins.count - channels
            guard base >= 0, let left = ins[base].mData else { return }
            let right = channels >= 2 ? (ins[base + 1].mData ?? left) : left
            frames = min(Int(ins[base].mDataByteSize) / MemoryLayout<Float>.size, scratchFrames)
            let l = left.assumingMemoryBound(to: Float.self)
            let r = right.assumingMemoryBound(to: Float.self)
            for f in 0..<frames {
                scratch[f * 2] = l[f]
                scratch[f * 2 + 1] = r[f]
            }
        }
        guard frames > 0 else { return }

        let before = LevelMeter.measure(scratch, count: frames * 2)
        statsLock.lock()
        if keepsHeard {
            let count = min(frames, heard.count - heardCount)
            if count > 0 {
                for f in 0..<count { heard[heardCount + f] = (scratch[f * 2] + scratch[f * 2 + 1]) * 0.5 }
                heardCount += count
            }
        }
        for slot in 0..<2 where kept[slot].on {
            let at = kept[slot].count
            let count = min(frames, kept[slot].samples.count - at)
            if count > 0 {
                for f in 0..<count { kept[slot].samples[at + f] = (scratch[f * 2] + scratch[f * 2 + 1]) * 0.5 }
                kept[slot].count = at + count
            }
        }
        statsLock.unlock()
        processor.process(scratch, frames: frames, channels: 2)
        let after = LevelMeter.measure(scratch, count: frames * 2)

        if let at = outs.indices.first(where: { outs[$0].mNumberChannels >= 2 && outs[$0].mData != nil }) {
            let buffer = outs[at]
            let outChannels = Int(buffer.mNumberChannels)
            let room = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * outChannels)
            let samples = buffer.mData!.assumingMemoryBound(to: Float.self)
            for f in 0..<min(frames, room) {
                samples[f * outChannels] = scratch[f * 2]
                samples[f * outChannels + 1] = scratch[f * 2 + 1]
            }
        } else {
            // One stream per channel: left in the first, right in the second.
            let mono = outs.indices.filter { outs[$0].mNumberChannels == 1 && outs[$0].mData != nil }
            if mono.count >= 2 {
                let l = outs[mono[0]].mData!.assumingMemoryBound(to: Float.self)
                let r = outs[mono[1]].mData!.assumingMemoryBound(to: Float.self)
                let room = Int(outs[mono[0]].mDataByteSize) / MemoryLayout<Float>.size
                for f in 0..<min(frames, room) {
                    l[f] = scratch[f * 2]
                    r[f] = scratch[f * 2 + 1]
                }
            }
        }

        statsLock.lock()
        callbacks += 1
        if before.peak > 0.0005 { audible += Int64(frames) }
        meter.add(input: before, output: after, samples: frames * 2)
        matchSeen = processor.matchDB
        statsLock.unlock()
    }

    private func readTapFormat() throws {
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
        else { throw Failure.message("the sound is not 32-bit float") }
        tapChannels = max(1, Int(format.mChannelsPerFrame))
        tapInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
    }

    /// Whether the Mac's output is no longer the one this started on.
    func outputDeviceChanged() -> Bool {
        guard let now = try? Self.defaultOutputDevice() else { return false }
        return now != startedOn
    }

    // MARK: Devices and processes

    /// The apps that have audio and are not LyricBar.
    static func otherProcesses() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects) == noErr else { return [] }
        let me = getpid()
        return objects.filter { object in
            var pidAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            guard AudioObjectGetPropertyData(object, &pidAddress, 0, nil, &pidSize, &pid) == noErr else { return false }
            return pid != me
        }
    }

    /// How many channels each stream of a device has.
    private static func streams(_ device: AudioObjectID, scope: AudioObjectPropertyScope) throws -> [Int] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size)
        guard status == noErr else { throw Failure.step("reading the device's streams", status) }
        guard size > 0 else { return [] }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw)
        guard status == noErr else { throw Failure.step("reading the device's streams", status) }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.map { Int($0.mNumberChannels) }
    }

    private static func nominalRate(_ device: AudioDeviceID) -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate = 0.0
        var size = UInt32(MemoryLayout<Double>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr, rate >= 8_000 else { return 48_000 }
        return rate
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
