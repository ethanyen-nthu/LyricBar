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
    /// The key of the song playing, once it is known; the pitch card shows it.
    @Published private(set) var songKey: SongKey?
    /// Whether a song is playing whose key is still being worked out.
    @Published private(set) var findingKey = false
    /// The other keys it could be, likeliest first, for when the answer is wrong.
    @Published private(set) var otherKeys: [SongKey] = []
    private var keptKey = false
    private var songID: String?
    private var finder: KeyFinder?
    private var songSince = Date.distantPast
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
    private var lastApplied: AudioEffectSettings?
    /// Gives the sound back some time after the one switch for all effects went off.
    private var restTask: Task<Void, Never>?
    /// The settings that last failed, so the same ones are not tried again and again.
    private var failedFor: AudioEffectSettings?
    private var listeners: [(address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []
    /// A start that failed, or effects taken away because nothing came through, are tried again a few times,
    /// a little later each time: just after the Mac starts or wakes its sound system is often not ready yet.
    private var retryTask: Task<Void, Never>?
    private var attempts = 0
    private var wakeObserver: NSObjectProtocol?

    /// Follows which song is playing, for its key. Touches no sound, so test runs do this much too.
    func followSongs(store: PreferencesStore, controller: LyricsController) {
        self.store = store
        controller.$snapshot
            .map(\.?.trackID)
            .combineLatest(store.$prefs.map { Self.speedSuffix($0) }.removeDuplicates())
            .map { [weak self] id, suffix in self?.songKeyID(id, suffix) }
            .removeDuplicates()
            .sink { [weak self] id in DispatchQueue.main.async { self?.songChanged(to: id) } }
            .store(in: &cancellables)
    }

    func attach(store: PreferencesStore, controller: LyricsController) {
        followSongs(store: store, controller: controller)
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

    // MARK: The song's key

    /// A video whose pitch follows its speed is in another key at each speed.
    private static func speedSuffix(_ prefs: Preferences) -> String {
        prefs.browserSpeedOn && prefs.browserSpeedPitch && abs(prefs.browserSpeed - 1) > 0.011
            ? String(format: "@%.2f", prefs.browserSpeed) : ""
    }

    private func songKeyID(_ id: String?, _ suffix: String) -> String? {
        guard let id else { return nil }
        let inBrowser = id.hasPrefix("youtube:") || id.hasPrefix("ytchapter:") || id.hasPrefix("web:")
        return inBrowser ? id + suffix : id
    }

    private func songChanged(to id: String?) {
        songID = id
        finder = nil
        songSince = Date()
        songKey = id.flatMap { store?.prefs.songKeys[$0] }
        findingKey = false
        otherKeys = []
        keptKey = false
        reconfigure()
    }

    /// The person says what key the song is in, or (nil) leaves it to listening again.
    func setSongKey(_ key: SongKey?) {
        guard let id = songID else { return }
        store?.prefs.songKeys[id] = key
        finder = nil
        otherKeys = []
        keptKey = false
        songKey = key
        reconfigure()
    }

    /// How far the pitch is moved for the song playing.
    var semitones: Int {
        guard let s = store?.prefs.audioEffects, s.pitchOn else { return 0 }
        guard s.pitchToKey else { return Int(s.pitchSemitones.rounded()) }
        // Until its key is known a song plays as it is.
        return songKey?.semitones(toMajor: s.pitchKey) ?? 0
    }

    /// The sound comes from the Mac's own speakers, seen each time the effects start, which they do when the output changes.
    private var onSmallSpeakers = false

    /// What is on, for the log: a report about an effect is hard to follow without knowing when it was switched.
    private var lastOn = ""
    private func noteWhatIsOn(_ s: AudioEffectSettings) {
        let on: [(Bool, String)] = [
            (s.bassOn, "bass boost \(Int(s.bassAmount * 100))%"), (s.harmonyOn, "harmony \(s.harmony.rawValue)"), (s.equalizerOn, "equalizer"),
            (s.eightDOn, "8D"), (s.reverbOn, "reverb"), (s.lofiOn, "lo-fi"), (s.muffleOn, "muffled"), (s.vocalCutOn, "vocal remover"),
            (s.wideOn, "wider"), (s.surroundOn, "surround \(Int(s.surroundAmount * 100))%"), (s.voiceOn, "clear voices \(Int(s.voiceAmount * 100))%"), (s.nightOn, "late night"), (s.pitchOn, "pitch"), (s.blockNoiseOn, "block noise"),
        ]
        let names = (s.paused ? [(true, "off for now")] : []) + on.filter(\.0)
        let kinds = names.map { $0.1.prefix { !$0.isNumber } }.joined()
        guard kinds != lastOn else { return }
        lastOn = kinds
        EventLog.shared.note("sound effects set to: \(names.isEmpty ? "none" : names.map(\.1).joined(separator: ", "))")
    }

    /// The major key with the notes that are heard now, for a harmony to stay in.
    var harmonyScale: Int? { songKey?.shifted(by: semitones).scale }

    /// The settings as the sound needs them: with a key to move to, the number of steps for this song.
    private func resolved(_ settings: AudioEffectSettings) -> AudioEffectSettings {
        var out = settings.pitchOn && settings.pitchToKey ? settings.resolvingPitch(to: semitones) : settings
        out.harmonyScale = harmonyScale
        out.onSmallSpeakers = onSmallSpeakers
        return out.asHeard
    }

    private func reconfigure() {
        guard #available(macOS 14.2, *), let settings = store?.prefs.audioEffects,
              let running = engine as? AudioEffectsEngine, running.isRunning else { return }
        running.configure(resolved(settings))
    }

    /// Hands the music heard since the last time to the key finder. It listens whenever the effects are on, so
    /// the key is usually known by the time the pitch card is opened, and goes on through the song, because a mix
    /// or a mashup changes key on the way.
    @available(macOS 14.2, *)
    private func listenForKey(_ running: AudioEffectsEngine) {
        guard let store, playing, let id = songID, store.prefs.songKeys[id]?.byHand != true else {
            if findingKey { findingKey = false }
            _ = running.takeHeard(false)
            return
        }
        let sound = running.takeHeard(true)
        if songKey == nil, !findingKey { findingKey = true }
        // The end of the song before may still be in the first moment.
        guard Date().timeIntervalSince(songSince) > 0.9, !sound.isEmpty else { return }
        let rate = running.processor.sampleRate
        var working = finder.flatMap { $0.sampleRate == rate ? $0 : nil } ?? KeyFinder(sampleRate: rate, hint: songKey)
        working.add(sound)
        finder = working
        if working.others != otherKeys { otherKeys = working.others }
        guard let found = working.key else { return }
        if found != songKey {
            let moved = found.scale != songKey?.scale
            songKey = found
            findingKey = false
            if moved {
                EventLog.shared.note(String(format: "song key: %@ %@ after %.0f s (%.0f%% sure), pitch moved by %ld",
                                            MusicalKey.name(found.tonic), found.minor ? "minor" : "major", working.seconds, working.confidence * 100, semitones))
                reconfigure()
            }
        }
        // Kept for the next time once, while it is about the beginning, where the next time starts.
        if working.seconds >= 25, !keptKey {
            keptKey = true
            if store.prefs.songKeys.count >= 1_000, let old = store.prefs.songKeys.first(where: { !$0.value.byHand })?.key {
                store.prefs.songKeys[old] = nil
            }
            if store.prefs.songKeys[id] != found { store.prefs.songKeys[id] = found }
        }
    }

    /// The engine changing the sound right now, for whoever wants the music as it was before that.
    @available(macOS 14.2, *)
    var runningEngine: AudioEffectsEngine? {
        (engine as? AudioEffectsEngine).flatMap { $0.isRunning ? $0 : nil }
    }

    // MARK: Starting and stopping

    private func apply() {
        guard let store else { return }
        let settings = store.prefs.audioEffects
        let before = lastApplied
        lastApplied = settings
        if let before, settings.resumes(after: before) {
            store.prefs.audioEffects.paused = false
            return
        }
        noteWhatIsOn(settings)
        restTask?.cancel()
        if settings.paused, settings.isOn, #available(macOS 14.2, *), let running = engine as? AudioEffectsEngine, running.isRunning {
            // The path stays for a minute, so that comparing with and without is instant, and then the sound is given back.
            running.configure(resolved(settings))
            restTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard !Task.isCancelled, let self, self.store?.prefs.audioEffects.isHeard == false else { return }
                self.rest()
            }
            return
        }
        // The sound stays routed through LyricBar for as long as an effect is switched on, even
        // while the sliders are flat. Taking the path down and building it again each time a
        // slider left or came back to zero is what made the sound glitch.
        guard settings.isHeard else {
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
            running.configure(resolved(settings))
            return
        }
        if failedFor == settings { return }
        retryTask?.cancel()
        attempts = 0
        begin(settings)
    }

    /// Gives the sound back while the one switch is off. A path that is kept must not outlive a sleep or a change of output.
    private func rest() {
        restTask?.cancel()
        guard engine != nil else { return }
        shutDown()
        status = .off
        EventLog.shared.note("sound effects: off for now, the sound was given back")
    }

    @available(macOS 14.2, *)
    private func begin(_ settings: AudioEffectSettings) {
        onSmallSpeakers = DefaultOutput.device().map(OutputDevices.isOwnSpeaker) ?? false
        let ready = resolved(settings)
        let new = AudioEffectsEngine(settings: ready)
        watchHardware()
        do {
            try new.start(settings: ready)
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
                  let settings = self.store?.prefs.audioEffects, settings.isHeard,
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
        guard let settings = store?.prefs.audioEffects, settings.isHeard else {
            rest()
            return
        }
        wakeTask?.cancel()
        recheck?.cancel()
        retryTask?.cancel()
        attempts = 0
        wakeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.wakeTask = nil
            guard let settings = self.store?.prefs.audioEffects, settings.isHeard else {
                self.rest()
                return
            }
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
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                self.listenForKey(running)
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                seconds += 1
                if seconds == 30 { self.attempts = 0 }
                let counts = running.counts
                self.noteLevel(running.takeLevel())
                self.listenForKey(running)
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
        for selector in [kAudioHardwarePropertyProcessObjectList, DefaultOutput.watchedSelector] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let outputChanged = selector == DefaultOutput.watchedSelector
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
            guard let settings = self.store?.prefs.audioEffects, settings.isHeard else {
                self.rest()
                return
            }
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
