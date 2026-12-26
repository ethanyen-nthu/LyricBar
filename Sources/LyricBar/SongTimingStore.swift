// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation
import LyricBarCore

/// The timing found for each song by following its singing, kept in a small file on this Mac (numbers only: no sound
/// and no lyrics), so that a song is right from its first second the next time.
@MainActor
final class SongTimingStore: ObservableObject {
    private static let limit = 3_000

    @Published private(set) var count = 0
    private var songs: [String: SongTiming] = [:]
    private let file: URL?
    private var saving: Task<Void, Never>?

    /// `file` nil keeps everything in memory only (test runs).
    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let kept = try? JSONDecoder().decode([String: SongTiming].self, from: data) {
            songs = kept
        }
        count = songs.count
    }

    static func standardFile() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LyricBar", isDirectory: true).appendingPathComponent("song-timings.json")
    }

    subscript(id: String) -> SongTiming? { songs[id] }

    func keep(_ timing: SongTiming, for id: String) {
        songs[id] = timing
        if songs.count > Self.limit, let oldest = songs.min(by: { $0.value.savedAt < $1.value.savedAt })?.key { songs[oldest] = nil }
        changed()
    }

    func forget(_ id: String) {
        guard songs.removeValue(forKey: id) != nil else { return }
        changed()
    }

    func forgetAll() {
        songs = [:]
        changed()
    }

    private func changed() {
        if count != songs.count { count = songs.count }
        // A song's answer comes in many times over: they are written together, at most twice a minute.
        guard file != nil, saving == nil else { return }
        saving = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled else { return }
            self?.save(waiting: false)
        }
    }

    /// Writes what is not written yet, before LyricBar quits.
    func saveNow() {
        guard saving != nil else { return }
        save(waiting: true)
    }

    private func save(waiting: Bool) {
        saving?.cancel()
        saving = nil
        guard let file else { return }
        let songs = songs
        let write: @Sendable () -> Void = {
            guard let data = try? JSONEncoder().encode(songs) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        if waiting { Self.disk.sync(execute: write) } else { Self.disk.async(execute: write) }
    }

    /// One write after the other.
    private static let disk = DispatchQueue(label: "app.lyricbar.timings", qos: .utility)
}
