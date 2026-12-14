// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Combine
import CoreAudio
import Foundation
import LyricBarCore

/// Runs the equalizer and 8D effects on the Mac's sound while they are switched on, and takes them
/// away again the moment anything looks wrong, which gives the apps' own sound straight back.
///
/// It never starts by itself: with every effect off, nothing here touches the sound at all.
@MainActor
final class SoundEffects: ObservableObject {
    static let shared = SoundEffects()

    enum Status: Equatable {
        case off
        /// Changing the sound of this many apps.
        case running(Int)
        /// On, but no app is making sound yet.
        case waiting
        /// On and started, but no sound reached it while music was playing: macOS is probably not allowing it.
        case heardNothing
        case unavailable(String)
    }

    @Published private(set) var status: Status = .off
    /// How loud the music is going in and coming out, over the last few seconds (nil when nothing
    /// is playing or the effects are off), and how much the volume match is giving back.
    @Published private(set) var level: LevelMeter.Reading?
    @Published private(set) var givingBack = 0.0
    private var recentLevels: [LevelMeter.Reading] = []
    private var quietPolls = 0

    private var store: PreferencesStore?
    private var engine: AnyObject?
    private var cancellables = Set<AnyCancellable>()
    private var watchdog: Task<Void, Never>?
    private var recheck: Task<Void, Never>?
    private var playing = false
    /// The settings that last failed, so the same ones are not tried again and again.
    private var failedFor: AudioEffectSettings?
    private var listeners: [(address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []

    func attach(store: PreferencesStore, controller: LyricsController) {
        self.store = store
        store.$prefs
            .map(\.audioEffects)
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.apply() } }
            .store(in: &cancellables)
        controller.$snapshot
            .map { $0?.isPlaying == true }
            .removeDuplicates()
            .sink { [weak self] value in DispatchQueue.main.async { self?.playing = value } }
            .store(in: &cancellables)
        apply()
    }

    /// Puts the sound back as it was (the app is quitting, say).
    func stop() {
        shutDown()
        status = .off
    }

    // MARK: Starting and stopping

    private func apply() {
        guard let store else { return }
        let settings = store.prefs.audioEffects
        // The sound stays routed through LyricBar for as long as an effect is switched on, even
        // while the sliders are flat. Taking the path down and building it again each time a
        // slider left or came back to zero is what made the sound glitch.
        guard settings.isOn else {
            failedFor = nil
            shutDown()
            status = .off
            return
        }
        guard #available(macOS 14.2, *) else {
            status = .unavailable(tr("Needs macOS 14.2 or later"))
            return
        }
        if let running = engine as? AudioEffectsEngine, running.isRunning {
            running.configure(settings)
            return
        }
        if failedFor == settings { return }
        begin(settings)
    }

    @available(macOS 14.2, *)
    private func begin(_ settings: AudioEffectSettings) {
        let new = AudioEffectsEngine(settings: settings)
        watchHardware()
        do {
            try new.start(settings: settings)
            engine = new
            failedFor = nil
            status = .running(new.included.count)
            EventLog.shared.note("sound effects: on (\(new.layout))")
            startWatchdog(new)
        } catch AudioEffectsEngine.Failure.waiting {
            status = .waiting
            EventLog.shared.note("sound effects: waiting for an app to make sound")
        } catch {
            failedFor = settings
            status = .unavailable("\(error)")
            EventLog.shared.note("sound effects: could not start: \(error)")
        }
    }

    /// Adds what the engine heard in the last second to the few before it.
    @available(macOS 14.2, *)
    private func noteLevel(_ taken: (reading: LevelMeter.Reading?, giving: Double)) {
        givingBack = taken.giving
        if let reading = taken.reading {
            quietPolls = 0
            recentLevels.append(reading)
            if recentLevels.count > 4 { recentLevels.removeFirst(recentLevels.count - 4) }
            let n = Double(recentLevels.count)
            let merged = LevelMeter.Reading(
                inputDB: recentLevels.map(\.inputDB).reduce(0, +) / n,
                outputDB: recentLevels.map(\.outputDB).reduce(0, +) / n,
                inputPeakDB: recentLevels.map(\.inputPeakDB).max() ?? 0,
                outputPeakDB: recentLevels.map(\.outputPeakDB).max() ?? 0
            )
            if level != merged { level = merged }
        } else {
            quietPolls += 1
            if quietPolls >= 6 { clearLevel() }
        }
    }

    private func clearLevel() {
        recentLevels = []
        quietPolls = 0
        if level != nil { level = nil }
        if givingBack != 0 { givingBack = 0 }
    }

    private func shutDown() {
        clearLevel()
        watchdog?.cancel()
        watchdog = nil
        recheck?.cancel()
        recheck = nil
        if #available(macOS 14.2, *) {
            (engine as? AudioEffectsEngine)?.stop()
        }
        engine = nil
        for item in listeners {
            var address = item.address
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, item.block)
        }
        listeners = []
    }

    /// Gives the sound back and says why.
    private func giveUp(_ new: Status, _ why: String) {
        clearLevel()
        watchdog?.cancel()
        watchdog = nil
        if #available(macOS 14.2, *) { (engine as? AudioEffectsEngine)?.stop() }
        engine = nil
        failedFor = store?.prefs.audioEffects
        status = new
        EventLog.shared.note("sound effects: switched off, \(why)")
    }

    // MARK: Watching it work

    /// Two seconds in, the render callback must have run; and once a song has played for a few
    /// seconds, some sound must have come through. If not, the effects are taken away.
    @available(macOS 14.2, *)
    private func startWatchdog(_ running: AudioEffectsEngine) {
        watchdog?.cancel()
        watchdog = Task { [weak self, weak running] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self, let running else { return }
            if running.counts.callbacks == 0 {
                self.giveUp(.unavailable(tr("The sound could not be taken over.")), "the render callback never ran")
                return
            }
            var playingSince: Date?
            var audibleThen: Int64 = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                let counts = running.counts
                self.noteLevel(running.takeLevel())
                if self.playing {
                    if playingSince == nil {
                        playingSince = Date()
                        audibleThen = counts.audible
                    } else if let since = playingSince, Date().timeIntervalSince(since) > 5, counts.audible == audibleThen {
                        self.giveUp(.heardNothing, "music was playing for 5 s and nothing was heard")
                        return
                    }
                } else {
                    playingSince = nil
                }
            }
        }
    }

    /// An app that starts making sound after the effects began is not covered until they start
    /// again, and the Mac's output may change (headphones plugged in): start again for either.
    @available(macOS 14.2, *)
    private func watchHardware() {
        guard listeners.isEmpty else { return }
        for selector in [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultSystemOutputDevice] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor in self?.hardwareChanged() }
            }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block) == noErr {
                listeners.append((address, block))
            }
        }
    }

    private func hardwareChanged() {
        recheck?.cancel()
        recheck = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, let self, #available(macOS 14.2, *) else { return }
            guard let settings = self.store?.prefs.audioEffects, settings.isOn else { return }
            if let running = self.engine as? AudioEffectsEngine, running.isRunning {
                let now = Set(AudioEffectsEngine.otherProcesses())
                let deviceChanged = running.outputDeviceChanged()
                guard deviceChanged || !now.isSubset(of: running.included) else { return }
                EventLog.shared.note("sound effects: starting again (\(deviceChanged ? "the output changed" : "another app began making sound"))")
                running.stop()
                self.engine = nil
                self.watchdog?.cancel()
                self.begin(settings)
            } else if self.status == .waiting || self.failedFor == nil {
                self.begin(settings)
            }
        }
    }
}
