// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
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
    /// Where the effects are playing, for the Sound page ("" when they are off or not started).
    @Published private(set) var outputNote = ""
    private var recentLevels: [LevelMeter.Reading] = []
    private var quietPolls = 0

    private var store: PreferencesStore?
    private var engine: AnyObject?
    private var cancellables = Set<AnyCancellable>()
    private var watchdog: Task<Void, Never>?
    private var recheck: Task<Void, Never>?
    /// The start again that follows the Mac waking, kept apart from `recheck`: the sound system sends a burst
    /// of changes as it wakes, and each of them used to cancel this and then decide nothing needed doing,
    /// leaving the tap made before the sleep (deaf now) in place.
    private var wakeTask: Task<Void, Never>?
    private var playing = false
    /// The settings that last failed, so the same ones are not tried again and again.
    private var failedFor: AudioEffectSettings?
    private var listeners: [(address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []
    /// A start that failed, or effects taken away because nothing came through, are tried again a few times,
    /// a little later each time: just after the Mac starts or wakes its sound system is often not ready yet.
    private var retryTask: Task<Void, Never>?
    private var attempts = 0
    private var wakeObserver: NSObjectProtocol?

    func attach(store: PreferencesStore, controller: LyricsController) {
        self.store = store
        store.$prefs
            .map(\.audioEffects)
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.apply() } }
            .store(in: &cancellables)
        // A different output: the sound is taken off the old one and put on the new.
        store.$prefs
            .map(\.soundOutputUID)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.outputChoiceChanged() } }
            .store(in: &cancellables)
        controller.$snapshot
            .map { $0?.isPlaying == true }
            .removeDuplicates()
            .sink { [weak self] value in DispatchQueue.main.async { self?.playing = value } }
            .store(in: &cancellables)
        // The sound path made before the Mac slept is not to be trusted after it: make it again.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                if #available(macOS 14.2, *) { self?.macWoke() }
            }
        }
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
            let before = status
            let started = Date()
            failedFor = nil
            shutDown()
            status = .off
            if before != .off {
                EventLog.shared.note(String(format: "sound effects: off, took %.0f ms to give the sound back. %@",
                                            Date().timeIntervalSince(started) * 1000, AudioOutputReport.line()))
            }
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
        retryTask?.cancel()
        attempts = 0
        begin(settings)
    }

    /// What the Sound page says about where the sound is playing.
    @available(macOS 14.2, *)
    private static func note(for engine: AudioEffectsEngine) -> String {
        engine.outputFellBack
            ? String(format: tr("The output you chose is not connected, so the sound plays on %@."), engine.outputName)
            : String(format: tr("Playing on %@."), engine.outputName)
    }

    /// The person picked another output (or the Mac's own): start the effects again on it.
    private func outputChoiceChanged() {
        guard #available(macOS 14.2, *), let settings = store?.prefs.audioEffects, settings.isOn else { return }
        guard let running = engine as? AudioEffectsEngine, running.isRunning else { return }
        EventLog.shared.note("sound effects: starting again on another output")
        running.stop()
        engine = nil
        watchdog?.cancel()
        failedFor = nil
        begin(settings)
    }

    @available(macOS 14.2, *)
    private func begin(_ settings: AudioEffectSettings) {
        let new = AudioEffectsEngine(settings: settings)
        new.outputUID = store?.prefs.soundOutputUID ?? ""
        watchHardware()
        do {
            try new.start(settings: settings)
            engine = new
            failedFor = nil
            status = .running(new.included.count)
            outputNote = Self.note(for: new)
            EventLog.shared.note("sound effects: on (\(new.layout)); playing on \(new.outputName)\(new.outputFellBack ? " (the chosen output is not connected)" : "")")
            startWatchdog(new)
        } catch AudioEffectsEngine.Failure.waiting {
            status = .waiting
            EventLog.shared.note("sound effects: waiting for an app to make sound")
        } catch {
            failedFor = settings
            status = .unavailable("\(error)")
            EventLog.shared.note("sound effects: could not start: \(error)")
            scheduleRetry("could not start")
        }
    }

    /// Tries again after a wait, up to `limit` times in a row. The count starts over when the effects have
    /// worked for half a minute, when the person changes them, and when the Mac wakes.
    private func scheduleRetry(_ why: String, limit: Int = EffectRetryPlan.delays.count) {
        retryTask?.cancel()
        guard let delay = EffectRetryPlan.delay(attempt: attempts, limit: limit) else {
            if attempts > 0 {
                EventLog.shared.note("sound effects: not trying again by themselves (\(why)); switching an effect off and on does")
            }
            return
        }
        attempts += 1
        let attempt = attempts
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, #available(macOS 14.2, *),
                  let settings = self.store?.prefs.audioEffects, settings.isOn,
                  !((self.engine as? AudioEffectsEngine)?.isRunning ?? false) else { return }
            EventLog.shared.note("sound effects: trying again (attempt \(attempt), after: \(why))")
            self.failedFor = nil
            self.begin(settings)
        }
    }

    /// The Mac woke up. Its sound output comes back a moment later, and a tap made before then is deaf,
    /// so the effects start again from nothing once it has.
    @available(macOS 14.2, *)
    private func macWoke() {
        guard let settings = store?.prefs.audioEffects, settings.isOn else { return }
        wakeTask?.cancel()
        recheck?.cancel()
        retryTask?.cancel()
        attempts = 0
        wakeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.wakeTask = nil
            guard let settings = self.store?.prefs.audioEffects, settings.isOn else { return }
            EventLog.shared.note("sound effects: starting again after the Mac woke")
            (self.engine as? AudioEffectsEngine)?.stop()
            self.engine = nil
            self.watchdog?.cancel()
            self.failedFor = nil
            self.begin(settings)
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
        if !outputNote.isEmpty { outputNote = "" }
        retryTask?.cancel()
        retryTask = nil
        watchdog?.cancel()
        watchdog = nil
        recheck?.cancel()
        recheck = nil
        wakeTask?.cancel()
        wakeTask = nil
        if #available(macOS 14.2, *), let running = engine as? AudioEffectsEngine {
            running.stop()
            if let problem = running.stopProblem {
                EventLog.shared.note("sound effects: giving the sound back had a problem: \(problem)")
            }
        }
        engine = nil
        for item in listeners {
            var address = item.address
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, item.block)
        }
        listeners = []
    }

    /// Gives the sound back and says why.
    private func giveUp(_ new: Status, _ why: String, retries: Int = EffectRetryPlan.delays.count) {
        clearLevel()
        if !outputNote.isEmpty { outputNote = "" }
        watchdog?.cancel()
        watchdog = nil
        if #available(macOS 14.2, *) { (engine as? AudioEffectsEngine)?.stop() }
        engine = nil
        failedFor = store?.prefs.audioEffects
        status = new
        EventLog.shared.note("sound effects: switched off, \(why)")
        scheduleRetry(why, limit: retries)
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
            var seconds = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                seconds += 1
                if seconds == 30 { self.attempts = 0 }
                let counts = running.counts
                self.noteLevel(running.takeLevel())
                if self.playing {
                    if playingSince == nil {
                        playingSince = Date()
                        audibleThen = counts.audible
                    } else if let since = playingSince, Date().timeIntervalSince(since) > 5, counts.audible == audibleThen {
                        self.giveUp(.heardNothing, "music was playing for 5 s and nothing was heard", retries: EffectRetryPlan.mutingAttempts)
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
        // The device list too: the output that was chosen may have just been connected or switched off.
        for selector in [kAudioHardwarePropertyProcessObjectList, DefaultOutput.watchedSelector, kAudioHardwarePropertyDevices] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let outputChanged = selector != kAudioHardwarePropertyProcessObjectList
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor in self?.hardwareChanged(outputChanged: outputChanged) }
            }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block) == noErr {
                listeners.append((address, block))
            }
        }
    }

    /// When the Mac's output last changed: the sound system needs a moment to settle after that.
    private var outputChangedAt: Date?
    /// How often the effects started again by themselves since LyricBar began, and the last time, for the diagnostics.
    private var restartsForApps = 0
    private var restartsForOutput = 0
    private var lastRestart = ""

    /// What the effects restarts have been, in a line.
    func restartSummary() -> String {
        let total = restartsForApps + restartsForOutput
        guard total > 0 else { return "Sound effects restarts: none since LyricBar started" }
        return "Sound effects restarts: \(total) since LyricBar started (\(restartsForApps) for an app that began making sound, \(restartsForOutput) for a changed output); last: \(lastRestart)"
    }

    private func hardwareChanged(outputChanged: Bool) {
        if outputChanged { outputChangedAt = Date() }
        // The Mac has just woken and will start the effects again from nothing in a moment: nothing to add to that.
        guard wakeTask == nil else { return }
        // An app that starts making sound (the next song, the next video) is left out of the effects until
        // they start again, so that wait is short; a changed output needs the longer one to settle.
        let settle = max(0, 0.8 - Date().timeIntervalSince(outputChangedAt ?? .distantPast))
        let wait = outputChanged ? 0.8 : max(0.12, settle)
        recheck?.cancel()
        recheck = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, let self, #available(macOS 14.2, *) else { return }
            guard let settings = self.store?.prefs.audioEffects, settings.isOn else { return }
            if let running = self.engine as? AudioEffectsEngine, running.isRunning {
                let now = Set(AudioEffectsEngine.otherProcesses())
                let deviceChanged = running.outputDeviceChanged()
                guard deviceChanged || !now.isSubset(of: running.included) else { return }
                let began = Date()
                EventLog.shared.note("sound effects: starting again (\(deviceChanged ? "the output changed" : "another app began making sound"))")
                running.stop()
                self.engine = nil
                self.watchdog?.cancel()
                self.begin(settings)
                if deviceChanged { self.restartsForOutput += 1 } else { self.restartsForApps += 1 }
                self.lastRestart = String(format: "%@, %@, took %.0f ms", Date.now.formatted(date: .omitted, time: .standard),
                                          deviceChanged ? "output changed" : "another app", Date().timeIntervalSince(began) * 1000)
            } else if self.status == .waiting || self.failedFor == nil {
                self.begin(settings)
            } else if case .unavailable = self.status {
                // It could not start before (often because the Mac had only just started and its output
                // was not there yet), and now the output or the apps making sound have changed: try again.
                EventLog.shared.note("sound effects: trying again (the sound system changed)")
                self.retryTask?.cancel()
                self.failedFor = nil
                self.begin(settings)
            }
        }
    }
}
