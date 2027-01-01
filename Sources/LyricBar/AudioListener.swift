// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AVFoundation
import Foundation
import LyricBarCore
import Speech

/// Asks for Speech Recognition outside the main actor, because macOS answers on another thread.
private func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
    await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
        SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
    }
}

/// One stretch of the music being turned into words by the Mac's own speech recognition.
/// Sound goes in as it is played (`append`, from the audio thread); words come out at the end.
private final class ListeningWindow: @unchecked Sendable {
    struct Heard {
        var segments: [(time: Double, text: String)]
        var failure: String?
        /// How sure speech recognition is of its words, from 0 to 1.
        var sureness = 0.0
    }

    private let request = SFSpeechAudioBufferRecognitionRequest()
    private let format: AVAudioFormat
    private let lock = NSLock()
    private var task: SFSpeechRecognitionTask?
    private var segments: [(time: Double, text: String)] = []
    private var failure: String?
    private var sureness = 0.0
    private var done = false
    private var ended = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var frameCount = 0
    private var loudCount = 0

    init?(recognizer: SFSpeechRecognizer, sampleRate: Double, hints: [String] = []) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false) else {
            return nil
        }
        self.format = format
        // Nothing leaves the Mac: recognition is done by the model on this machine, or not at all.
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        // The words the lyrics have, so that sung ones are recognized more often.
        request.contextualStrings = hints
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            self?.received(result, error)
        }
    }

    /// Called on the audio thread with each stretch of the music, as one channel.
    func append(_ samples: [Float]) {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        if let channel = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { source in
                if let base = source.baseAddress { channel.update(from: base, count: samples.count) }
            }
        }
        var loud = 0
        for value in samples where abs(value) > 0.001 { loud += 1 }
        if note(frames: samples.count, loud: loud) { request.append(buffer) }
    }

    private func note(frames: Int, loud: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        frameCount += frames
        loudCount += loud
        return !ended
    }

    /// How many sound samples arrived, and what share of them were not silence.
    var counts: (frames: Int, loudShare: Double) {
        lock.lock(); defer { lock.unlock() }
        return (frameCount, frameCount > 0 ? Double(loudCount) / Double(frameCount) : 0)
    }

    private func received(_ result: SFSpeechRecognitionResult?, _ error: Error?) {
        lock.lock()
        if let result {
            let words = result.bestTranscription.segments
            segments = words.map { (time: $0.timestamp, text: $0.substring) }
            sureness = words.reduce(0) { $0 + Double($1.confidence) } / Double(max(1, words.count))
        }
        if let error, segments.isEmpty { failure = error.localizedDescription }
        lock.unlock()
        if error != nil || result?.isFinal == true { complete() }
    }

    private func complete() {
        lock.lock()
        done = true
        let pending = waiter
        waiter = nil
        lock.unlock()
        pending?.resume()
    }

    private func markEnded() {
        lock.lock(); defer { lock.unlock() }
        ended = true
    }

    private func wait(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        if done {
            lock.unlock()
            continuation.resume()
            return
        }
        waiter = continuation
        lock.unlock()
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { [weak self] in self?.complete() }
    }

    private func result() -> Heard {
        lock.lock(); defer { lock.unlock() }
        return Heard(segments: segments, failure: failure, sureness: sureness)
    }

    /// Ends the sound and waits for the words (at most 20 seconds).
    func finish() async -> Heard {
        markEnded()
        request.endAudio()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            wait(continuation)
        }
        return result()
    }

    /// Gives up on this window.
    func cancel() {
        markEnded()
        task?.cancel()
        complete()
    }
}

/// The music as the player makes it, for speech recognition. While LyricBar's sound effects are on, what comes out of
/// the Mac is LyricBar's own changed copy; listening to that (or to both at once, as it did until 0.7.57) gave speech
/// recognition a song with an echo on top. So the sound is taken from where the effects get it, before anything is
/// done to it, and without effects from the other apps only.
@available(macOS 14.2, *)
@MainActor
final class MusicEar {
    /// Which of the engine's two readers this is.
    private let slot: Int

    init(slot: Int = 0) { self.slot = slot }

    /// False once the effects were switched on or off, or started again, since the sound was last asked for.
    var isCurrent: Bool { opened && SoundEffects.shared.runningEngine === engine }

    private var tap: SystemAudioTap?
    private var engine: AudioEffectsEngine?
    private var sink: (@Sendable ([Float]) -> Void)?
    private var pump: Task<Void, Never>?
    private(set) var sampleRate = 48_000.0
    private var opened = false

    /// Gets ready for the next stretch: the effects may have been switched on or off, or started again, since the last.
    func prepare() throws {
        let running = SoundEffects.shared.runningEngine
        if opened, running === engine, running != nil || tap != nil { return }
        stop()
        if let running {
            engine = running
            sampleRate = running.processor.sampleRate
        } else {
            let new = SystemAudioTap()
            try new.start(withoutLyricBar: true)
            tap = new
            sampleRate = new.sampleRate
        }
        opened = true
    }

    /// Sends the sound from now on to `next`; what is left of the stretch before still goes to the one before.
    func setSink(_ next: (@Sendable ([Float]) -> Void)?) {
        guard let engine else {
            tap?.setSink(next)
            return
        }
        let rest = engine.takeForListening(next != nil, slot: slot)
        if let sink, !rest.isEmpty { sink(rest) }
        sink = next
        pump?.cancel()
        guard next != nil else { return }
        pump = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled, let self, let engine = self.engine else { return }
                let sound = engine.takeForListening(true, slot: slot)
                if !sound.isEmpty { self.sink?(sound) }
            }
        }
    }

    func stop() {
        pump?.cancel()
        pump = nil
        sink = nil
        _ = engine?.takeForListening(false, slot: slot)
        engine = nil
        tap?.setSink(nil)
        tap?.stop()
        tap = nil
        opened = false
    }
}

/// Listens to the music that is playing, for a little while, and works out when the words in it are
/// really sung, so that lyrics timed against another recording, or a player that reports its position
/// a little off, can be lined up with what is actually heard.
///
/// It takes the sound the Mac is playing (the same system-audio capture the sound bars use, with
/// the same permission), hands it in windows of 40 seconds to Apple's speech recognition running on
/// this Mac, and compares the words that come out, and when each one was, with the lyric lines
/// (`AudioListening`, which is tested). Nothing is recorded, stored or sent anywhere.
///
/// Recognition of singing over instruments is unreliable, so a shift is taken only when several
/// lines agree on it, in the same way for two windows in a row (or very many lines at once).
@MainActor
final class AudioListener {
    static let shared = AudioListener()

    /// Where the song is, as the player says.
    struct Reading {
        var position: Double
        var playing: Bool
        var rate: Double
    }

    enum Outcome {
        /// The words are sung this much later (positive) or earlier than the lyrics say.
        case move(AlignmentEstimate)
        /// The lyrics already fit what is heard.
        case fits(AlignmentEstimate)
        /// Nothing was learned, and why.
        case nothing(String)

        /// Whether listening to more of the song could still settle it: the sound came through, only the words did not.
        var isWorthMore: Bool {
            guard case .nothing(let why) = self else { return false }
            return why.hasPrefix("heard ") || why.hasPrefix("speech recognition heard no words")
        }
    }

    /// The languages listening is for, and whether this Mac can hear each without sending the sound anywhere.
    static func languages() -> [(code: String, name: String, ready: Bool)] {
        [("en-US", tr("English")), ("zh-TW", tr("Chinese")), ("ja-JP", tr("Japanese")), ("ko-KR", tr("Korean"))].map { code, name in
            (code, name, canHear(code))
        }
    }

    /// Whether the Mac has its own speech recognition for a language, or for a close relative of it.
    static func canHear(_ language: String) -> Bool {
        AudioListening.languageCandidates(for: language).contains {
            SFSpeechRecognizer(locale: Locale(identifier: $0))?.supportsOnDeviceRecognition == true
        }
    }

    private var busy = false

    /// Listens until it is sure, or has listened to as much as it will. `reading` says where the song
    /// is now (nil once it is no longer the song asked about); `progress` is told what is going on.
    func listen(
        lines: [(time: Double, text: String)],
        language: String,
        range: ClosedRange<Double>,
        reading: @escaping @MainActor () -> Reading?,
        progress: @escaping @MainActor (String) -> Void
    ) async -> Outcome {
        guard !busy else { return .nothing("already listening to another song") }
        busy = true
        defer { busy = false }
        guard #available(macOS 14.2, *) else { return .nothing("needs macOS 14.2 or later") }
        return await run(lines: lines, language: language, range: range, reading: reading, progress: progress)
    }

    @available(macOS 14.2, *)
    private func run(
        lines: [(time: Double, text: String)],
        language: String,
        range: ClosedRange<Double>,
        reading: @escaping @MainActor () -> Reading?,
        progress: @escaping @MainActor (String) -> Void
    ) async -> Outcome {
        let prepared = await recognizerReady(for: language)
        guard let recognizer = prepared.recognizer else { return .nothing(prepared.failure ?? "speech recognition is not available") }
        if let used = prepared.language, used != language { progress("listening in \(used): this Mac has no speech recognition of its own for \(language)") }

        let tap = MusicEar()
        do { try tap.prepare() } catch { return .nothing("could not listen to the sound: \(error)") }
        defer { tap.stop() }
        let hints = AudioListening.hints(from: lines.map(\.text))

        var listened = ListenedWords()
        var previous: AlignmentEstimate?
        var failure: String?
        var good = 0
        var attempts = 0
        while good < AudioListening.maximumWindows, attempts < AudioListening.maximumWindows + 3 {
            attempts += 1
            guard let first = await playing(reading) else {
                return .nothing("the song stopped or changed before enough was heard")
            }
            guard Self.speedCanBeFollowed(first.rate) else { return .nothing("it is playing at a speed that cannot be followed (\(String(format: "%.2f", first.rate))x)") }
            let rate = first.rate
            do { try tap.prepare() } catch { return .nothing("could not listen to the sound: \(error)") }
            guard let window = ListeningWindow(recognizer: recognizer, sampleRate: tap.sampleRate, hints: hints) else {
                return .nothing("speech recognition could not be set up")
            }
            tap.setSink { [window] samples in window.append(samples) }
            let began = ProcessInfo.processInfo.systemUptime
            // Where the song is as the first sound goes in (the recognizer took a moment to set up).
            let start = reading()?.position ?? first.position
            var interrupted = false
            while ProcessInfo.processInfo.systemUptime - began < AudioListening.windowLength {
                try? await Task.sleep(nanoseconds: 500_000_000)
                let waited = ProcessInfo.processInfo.systemUptime - began
                guard !Task.isCancelled, let now = reading(), now.playing, abs(now.rate - rate) < 0.01,
                      abs((now.position - start) - waited * rate) < 1.5
                else {
                    interrupted = true
                    break
                }
            }
            tap.setSink(nil)
            if Task.isCancelled {
                window.cancel()
                return .nothing("stopped")
            }
            if interrupted {
                // Paused, skipped to another place, or changed: what was heard cannot be placed in the song.
                window.cancel()
                progress("listening was interrupted (paused or moved), starting that part again")
                continue
            }

            let wall = ProcessInfo.processInfo.systemUptime - began
            let heard = await window.finish()
            let counts = window.counts
            let audio = Double(counts.frames) / tap.sampleRate
            if counts.loudShare < 0.02 {
                return .nothing("it heard only silence: allow LyricBar under System Settings, Privacy & Security, Screen & System Audio Recording")
            }
            guard abs(audio - wall) < 2.5 else {
                progress("the sound did not arrive steadily (\(Int(audio)) s of sound in \(Int(wall)) s), starting that part again")
                continue
            }
            if let why = heard.failure, heard.segments.isEmpty { failure = why }
            good += 1
            listened.add(start: start, length: min(audio, wall), rate: rate, segments: heard.segments)

            let estimate = AudioListening.estimate(lines: lines, listened: listened, range: range)
            let said = estimate.map { String(format: "%+.1f s from %d of %d lines", $0.offset, $0.agreeing, $0.tested) } ?? "no lyric lines matched yet"
            progress("heard \(listened.words.count) words in \(Int(listened.seconds)) s of the song: \(said)")
            switch AudioListening.verdict(previous: previous, latest: estimate) {
            case .move(let found): return .move(found)
            case .fits(let found): return .fits(found)
            case .needMore: previous = estimate
            }
        }
        if listened.words.isEmpty {
            return .nothing("speech recognition heard no words in \(Int(listened.seconds)) s of music" + (failure.map { " (\($0))" } ?? ""))
        }
        return .nothing("heard \(listened.words.count) words in \(Int(listened.seconds)) s, but too few matched the lyric lines to be sure")
    }

    /// Speech Recognition allowed, and a recognizer that works on this Mac in `language` (or why not).
    /// When the Mac has no model of its own for `language`, a sibling locale it does have is used
    /// (`AudioListening.languageCandidates`), and `language` in the result says which.
    private func recognizerReady(for language: String) async -> (recognizer: SFSpeechRecognizer?, failure: String?, language: String?) {
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined { status = await requestSpeechAuthorization() }
        switch status {
        case .authorized: break
        case .denied: return (nil, "Speech Recognition is turned off for LyricBar (System Settings, Privacy & Security, Speech Recognition)", nil)
        case .restricted: return (nil, "Speech Recognition is restricted on this Mac", nil)
        default: return (nil, "Speech Recognition was not allowed", nil)
        }
        let candidates = AudioListening.languageCandidates(for: language)
        var known = false
        var unavailable = false
        for code in candidates {
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: code)) else { continue }
            known = true
            guard recognizer.isAvailable else { unavailable = true; continue }
            guard recognizer.supportsOnDeviceRecognition else { continue }
            return (recognizer, nil, code)
        }
        if !known { return (nil, "speech recognition does not know the language \(language)", nil) }
        if unavailable { return (nil, "speech recognition is not available right now", nil) }
        return (nil, "this Mac has no speech recognition of its own for \(candidates.joined(separator: ", ")) (System Settings, Keyboard, Dictation, can add the language)", nil)
    }

    /// One window of sound being listened to: where in the song it began, and when (on the uptime clock).
    @available(macOS 14.2, *)
    private struct OpenWindow {
        var window: ListeningWindow
        var began: Double
        var start: Double
        var sampleRate: Double
    }

    @available(macOS 14.2, *)
    private func openWindow(recognizer: SFSpeechRecognizer, tap: MusicEar, hints: [String], at position: Double) -> OpenWindow? {
        guard (try? tap.prepare()) != nil,
              let window = ListeningWindow(recognizer: recognizer, sampleRate: tap.sampleRate, hints: hints) else { return nil }
        tap.setSink { [window] samples in window.append(samples) }
        return OpenWindow(window: window, began: ProcessInfo.processInfo.systemUptime, start: position, sampleRate: tap.sampleRate)
    }

    /// Listens from the start of a song until the first line of the lyrics is heard, or until the song
    /// is past `deadline` (a position in the song, in seconds). The sound goes to speech recognition in
    /// short windows that follow one another with no gap, and after each one the words heard so far are
    /// looked through for the first lines (`FirstLineListening`, which is tested).
    func listenForFirstLine(
        lines: [(time: Double, text: String)],
        language: String,
        deadline: Double,
        range: ClosedRange<Double>,
        reading: @escaping @MainActor () -> Reading?,
        progress: @escaping @MainActor (String) -> Void
    ) async -> Outcome {
        guard !busy else { return .nothing("already listening to another song") }
        busy = true
        defer { busy = false }
        guard #available(macOS 14.2, *) else { return .nothing("needs macOS 14.2 or later") }
        return await runFirstLine(lines: lines, language: language, deadline: deadline, range: range, reading: reading, progress: progress)
    }

    @available(macOS 14.2, *)
    private func runFirstLine(
        lines: [(time: Double, text: String)],
        language: String,
        deadline: Double,
        range: ClosedRange<Double>,
        reading: @escaping @MainActor () -> Reading?,
        progress: @escaping @MainActor (String) -> Void
    ) async -> Outcome {
        let prepared = await recognizerReady(for: language)
        guard let recognizer = prepared.recognizer else { return .nothing(prepared.failure ?? "speech recognition is not available") }
        if let used = prepared.language, used != language { progress("listening in \(used): this Mac has no speech recognition of its own for \(language)") }
        let tap = MusicEar()
        do { try tap.prepare() } catch { return .nothing("could not listen to the sound: \(error)") }
        defer { tap.stop() }
        let hints = AudioListening.hints(from: lines.map(\.text))

        guard let first = await playing(reading) else { return .nothing("the song stopped or changed before the first line was heard") }
        guard Self.speedCanBeFollowed(first.rate) else { return .nothing("it is playing at a speed that cannot be followed (\(String(format: "%.2f", first.rate))x)") }
        var rate = first.rate
        guard first.position <= deadline else { return .nothing("the song was already past where the first line could be heard") }
        guard var live = openWindow(recognizer: recognizer, tap: tap, hints: hints, at: reading()?.position ?? first.position) else {
            return .nothing("speech recognition could not be set up")
        }

        var listened = ListenedWords()
        var failure: String?
        var silent = 0
        var anyLoud = false
        while true {
            var interrupted = false
            while ProcessInfo.processInfo.systemUptime - live.began < FirstLineListening.chunkLength {
                try? await Task.sleep(nanoseconds: 500_000_000)
                let waited = ProcessInfo.processInfo.systemUptime - live.began
                guard !Task.isCancelled else {
                    live.window.cancel()
                    return .nothing("stopped")
                }
                guard let now = reading(), now.playing, abs(now.rate - rate) < 0.01, abs((now.position - live.start) - waited * rate) < 1.5 else {
                    interrupted = true
                    break
                }
            }
            if interrupted {
                // Paused, skipped to another place, or changed: what was heard cannot be placed in the song.
                live.window.cancel()
                tap.setSink(nil)
                progress("listening was interrupted (paused or moved), starting again")
                guard let again = await playing(reading) else { return .nothing("the song stopped or changed before the first line was heard") }
                guard again.position <= deadline else { return .nothing("the song was moved past where the first line could be heard") }
                guard Self.speedCanBeFollowed(again.rate) else { return .nothing("it is playing at a speed that cannot be followed (\(String(format: "%.2f", again.rate))x)") }
                rate = again.rate
                guard let reopened = openWindow(recognizer: recognizer, tap: tap, hints: hints, at: reading()?.position ?? again.position) else {
                    return .nothing("speech recognition could not be set up")
                }
                live = reopened
                continue
            }

            // The next window takes the sound before this one is finished, so nothing falls between them.
            let done = live
            let wall = ProcessInfo.processInfo.systemUptime - done.began
            guard let position = reading()?.position,
                  let next = openWindow(recognizer: recognizer, tap: tap, hints: hints, at: position)
            else {
                done.window.cancel()
                return .nothing("the song stopped or changed before the first line was heard")
            }
            live = next
            let heard = await done.window.finish()
            let counts = done.window.counts
            let audio = Double(counts.frames) / done.sampleRate
            if counts.loudShare >= 0.02 {
                anyLoud = true
                silent = 0
            } else {
                silent += 1
            }
            if abs(audio - wall) < 2.5 {
                if let why = heard.failure, heard.segments.isEmpty { failure = why }
                listened.add(start: done.start, length: min(audio, wall), rate: rate, segments: heard.segments)
                if let found = FirstLineListening.find(lines: lines, heard: listened.words, range: range) {
                    live.window.cancel()
                    let estimate = AlignmentEstimate(offset: found.offset, agreeing: found.agreeing, tested: found.tested)
                    return abs(found.offset) >= AudioListening.minimumShift ? .move(estimate) : .fits(estimate)
                }
            } else {
                progress("the sound did not arrive steadily (\(Int(audio)) s of sound in \(Int(wall)) s), starting that part again")
            }
            progress("listening for the first line: \(listened.words.count) words heard in \(Int(listened.seconds)) s so far")

            // Three windows of nothing at all is not an intro: the sound is not reaching the app.
            if silent >= 3 {
                live.window.cancel()
                return .nothing("it heard only silence: allow LyricBar under System Settings, Privacy & Security, Screen & System Audio Recording")
            }
            if live.start > deadline {
                live.window.cancel()
                break
            }
        }
        if !anyLoud { return .nothing("it heard only silence: allow LyricBar under System Settings, Privacy & Security, Screen & System Audio Recording") }
        if listened.words.isEmpty {
            return .nothing("speech recognition heard no words in \(Int(listened.seconds)) s of music" + (failure.map { " (\($0))" } ?? ""))
        }
        return .nothing("heard \(listened.words.count) words in \(Int(listened.seconds)) s, but the first lines did not turn up in them")
    }

    /// Writes down what is sung, one stretch after another with nothing left out between them, for as long as `heard` says
    /// to go on. It gets all words so far, each with its place in the song, after every stretch. The song may be paused
    /// or moved meanwhile. With several `languages` each is tried in turn, and the one that makes out most is kept.
    /// Returns why it ended.
    func writeDown(
        languages: [String],
        reading: @escaping @MainActor () -> Reading?,
        heard: @escaping @MainActor (_ words: [CaptionWord], _ seconds: Double) -> Bool
    ) async -> String {
        // The song before this one can still be waiting for its last words.
        for _ in 0..<60 where busy && !Task.isCancelled { try? await Task.sleep(nanoseconds: 500_000_000) }
        guard !busy, !Task.isCancelled else { return "stopped" }
        busy = true
        defer { busy = false }
        guard #available(macOS 14.2, *) else { return "needs macOS 14.2 or later" }
        var ears: [(recognizer: SFSpeechRecognizer, worth: Double?)] = []
        var problem = "speech recognition is not available"
        for language in languages {
            let prepared = await recognizerReady(for: language)
            if let recognizer = prepared.recognizer { ears.append((recognizer, nil)) } else { problem = prepared.failure ?? problem }
        }
        guard !ears.isEmpty else { return problem }
        let tap = MusicEar()
        do { try tap.prepare() } catch { return "could not listen to the sound: \(error)" }
        defer { tap.stop() }

        var words: [CaptionWord] = []
        var seconds = 0.0, silent = 0, poor = 0, which = 0
        while true {
            guard let first = await playing(reading, for: 3_600) else { return "the song stopped or changed" }
            guard Self.speedCanBeFollowed(first.rate) else { return "it is playing at a speed that cannot be followed" }
            guard var live = openWindow(recognizer: ears[which].recognizer, tap: tap, hints: [], at: reading()?.position ?? first.position) else {
                return "speech recognition could not be set up"
            }
            var isPlaying = true
            while isPlaying {
                while ProcessInfo.processInfo.systemUptime - live.began < Self.stretch {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    guard !Task.isCancelled else { live.window.cancel(); return "stopped" }
                    let waited = ProcessInfo.processInfo.systemUptime - live.began
                    guard let now = reading(), now.playing, abs(now.rate - first.rate) < 0.01, abs(now.position - live.start - waited * first.rate) < 1.5 else {
                        isPlaying = false
                        break
                    }
                }
                let done = live, mine = which
                let wall = ProcessInfo.processInfo.systemUptime - done.began
                // Those not tried yet take turns; after that the best one goes on, until it hears nothing for a while.
                if poor >= 3 { poor = 0; for i in ears.indices { ears[i].worth = nil } }
                if ears[which].worth != nil || ears.count > 1 {
                    which = ears.indices.first { $0 != mine && ears[$0].worth == nil } ?? ears.indices.max { (ears[$0].worth ?? 0) < (ears[$1].worth ?? 0) } ?? 0
                }
                if isPlaying {
                    guard let position = reading()?.position,
                          let next = openWindow(recognizer: ears[which].recognizer, tap: tap, hints: [], at: position)
                    else { done.window.cancel(); return "the song stopped or changed" }
                    live = next
                } else {
                    tap.setSink(nil)
                    guard wall > 8 else { done.window.cancel(); break }
                }
                let result = await done.window.finish()
                let counts = done.window.counts
                silent = counts.loudShare < 0.02 ? silent + 1 : 0
                if silent >= 4 { live.window.cancel(); return "it heard only silence" }
                // Worth: how many words, and how sure of them. Chinese and Japanese words are one or two characters.
                let worth = Double(result.segments.count) * (0.1 + result.sureness)
                ears[mine].worth = max(worth, (ears[mine].worth ?? 0) * 0.7)
                poor = worth < 4 ? poor + 1 : 0
                if words.isEmpty, poor >= 3, let why = result.failure { live.window.cancel(); return why }
                let length = min(Double(counts.frames) / done.sampleRate, wall)
                if abs(length - wall) < 2.5 {
                    seconds += length
                    words += result.segments.map { CaptionWord(time: done.start + $0.time * first.rate, text: $0.text) }
                    words.sort { $0.time < $1.time }
                    guard !Task.isCancelled, heard(words, seconds) else { live.window.cancel(); return "done" }
                }
            }
        }
    }

    /// How long a stretch that is written down is. Shorter ones cut more words in two, longer ones keep you waiting.
    private static let stretch = 25.0

    /// Speeds the sound can be matched to the song at: the words come out stretched, and their times scale with the speed.
    static func speedCanBeFollowed(_ rate: Double) -> Bool { rate >= 0.5 && rate <= 2 }

    /// Waits (up to a minute, or as long as is said) for the song to be playing; nil if it changes or never starts.
    private func playing(_ reading: @MainActor () -> Reading?, for seconds: Double = 60) async -> Reading? {
        for _ in 0..<Int(seconds * 2) {
            guard !Task.isCancelled, let now = reading() else { return nil }
            if now.playing { return now }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return nil
    }
}
