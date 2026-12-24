// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation
import LyricBarCore

/// Follows the singing in a song while it plays and says where its lyrics belong (`SingingFinder`, which is tested).
/// Needs no speech recognition and no language: only the sound, which is used on this Mac and thrown away.
@available(macOS 14.2, *)
@MainActor
final class SingingListener {
    static let shared = SingingListener()

    /// Where the sound waits between arriving on the audio thread and being looked at.
    private final class Basket: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []

        func add(_ more: [Float]) {
            lock.lock(); defer { lock.unlock() }
            samples += more
        }

        func take() -> [Float] {
            lock.lock(); defer { lock.unlock() }
            let out = samples
            samples = []
            return out
        }
    }

    /// Does the counting away from the main thread, so nothing on the screen waits for it.
    private actor Worker {
        private var finder: SingingFinder

        init(sampleRate: Double) { finder = SingingFinder(sampleRate: sampleRate) }

        func begin(at position: Double) { finder.begin(at: position) }
        func add(_ samples: [Float]) -> Double {
            finder.add(samples)
            return finder.heardSeconds
        }
        func answer(lines: [(time: Double, text: String)], range: ClosedRange<Double>) -> SingingFinder.Answer? {
            finder.answer(lines: lines, range: range)
        }
    }

    private var turn = 0

    /// Listens until the song has been heard long enough. `heard` gets every answer, sure or not, and says whether
    /// to go on; the return value is why it ended.
    func follow(
        lines: [(time: Double, text: String)],
        range: ClosedRange<Double>,
        reading: @escaping @MainActor () -> AudioListener.Reading?,
        heard: @escaping @MainActor (SingingFinder.Answer) -> Bool
    ) async -> String {
        // One song at a time: a new one takes over from the one before.
        turn += 1
        let mine = turn
        let ear = MusicEar(slot: 1)
        defer { ear.stop() }
        var worker: Worker?
        var workerRate = 0.0
        var next = 30.0
        var silent = 0.0

        while !Task.isCancelled, turn == mine {
            guard let start = await playing(reading) else { return "the song stopped or changed" }
            // A song that plays faster or slower has its pattern squeezed, which this does not follow.
            guard abs(start.rate - 1) < 0.01 else { return "it is not playing at its normal speed" }
            do { try ear.prepare() } catch { return "could not listen to the sound: \(error)" }
            if worker == nil || workerRate != ear.sampleRate {
                worker = Worker(sampleRate: ear.sampleRate)
                workerRate = ear.sampleRate
            }
            guard let worker else { return "could not start" }
            let basket = Basket()
            ear.setSink { basket.add($0) }
            guard let from = reading()?.position else { return "the song stopped or changed" }
            let began = ProcessInfo.processInfo.systemUptime
            await worker.begin(at: from)
            var got = 0.0

            while !Task.isCancelled, turn == mine {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let now = reading() else { return "the song changed" }
                let waited = ProcessInfo.processInfo.systemUptime - began
                let samples = basket.take()
                // Paused or moved: what comes now belongs somewhere else in the song. The same when the effects were
                // switched on or off, because the sound then comes from another place.
                guard now.playing, abs(now.rate - 1) < 0.01, abs(now.position - from - waited) < 0.6, ear.isCurrent else { break }
                got += Double(samples.count) / ear.sampleRate
                guard abs(got - waited) < 0.6 || waited < 2 else { break }
                let loud = samples.contains { abs($0) > 0.001 }
                silent = loud ? 0 : silent + 0.5
                if silent > 45 { return "it heard only silence" }
                let seconds = await worker.add(samples)
                guard seconds >= next else { continue }
                next = seconds + 10
                if let answer = await worker.answer(lines: lines, range: range), turn == mine, !Task.isCancelled {
                    guard heard(answer) else { return "done" }
                }
                if seconds >= SingingFinder.longest { return "heard enough" }
            }
            ear.setSink(nil)
        }
        return "stopped"
    }

    /// Waits (up to two minutes) for the song to be playing; nil if it changes or stays paused.
    private func playing(_ reading: @MainActor () -> AudioListener.Reading?) async -> AudioListener.Reading? {
        for _ in 0..<240 {
            guard !Task.isCancelled, let now = reading() else { return nil }
            if now.playing { return now }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return nil
    }
}
