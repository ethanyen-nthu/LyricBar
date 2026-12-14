// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// A folder of the person's own lyrics files ("Artist - Title.lrc"), read before anything is
/// looked up online, and optionally filled with the lyrics LyricBar finds.
public enum LyricsFolder {
    /// The number of a record that came from the folder.
    public static let recordID = -2_000_000_000_000

    /// "Artist - Title.lrc", with the characters a file name can't hold turned into spaces.
    public static func fileName(title: String, artist: String) -> String {
        let raw = [artist, title].filter { !$0.isEmpty }.joined(separator: " - ")
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        let cleaned = String(String.UnicodeScalarView(raw.unicodeScalars.map { banned.contains($0) ? " " : $0 }))
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        let name = String(cleaned.prefix(120)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return (name.isEmpty ? "lyrics" : name) + ".lrc"
    }

    /// The lyrics file for the song, if the folder (or a folder one level down, such as an
    /// artist's) has one named "Artist - Title", "Title - Artist" or just "Title". A name with
    /// both is preferred to the title alone. Nil when nothing fits or the file holds no words.
    public static func find(in folder: URL, for q: TrackQuery, fileManager: FileManager = .default) -> LRCLIBRecord? {
        let title = ChineseScript.matchKey(q.title)
        guard !title.isEmpty else { return nil }
        let artist = ChineseScript.matchKey(q.artist)
        let both: Set<String> = artist.isEmpty ? [title] : [artist + title, title + artist]

        var best: (url: URL, rank: Int)?
        func look(in directory: URL, depth: Int) {
            guard let entries = try? fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            ) else { return }
            for entry in entries {
                let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDirectory {
                    if depth < 1 { look(in: entry, depth: depth + 1) }
                    continue
                }
                let ext = entry.pathExtension.lowercased()
                guard ext == "lrc" || ext == "txt" else { continue }
                let key = ChineseScript.matchKey(entry.deletingPathExtension().lastPathComponent)
                let rank = both.contains(key) ? 2 : (key == title ? 1 : 0)
                // A .lrc beats a .txt of the same rank.
                let score = rank * 2 + (ext == "lrc" ? 1 : 0)
                if rank > 0, score > (best?.rank ?? 0) { best = (entry, score) }
            }
        }
        look(in: folder, depth: 0)

        guard let url = best?.url, let data = try? Data(contentsOf: url), data.count < 1_000_000 else { return nil }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? ""
        guard var record = LyricsImport.record(fromFile: text, title: q.title, artist: q.artist, album: q.album, duration: q.duration) else { return nil }
        record = LRCLIBRecord(
            id: recordID, trackName: record.trackName, artistName: record.artistName, albumName: record.albumName,
            duration: nil, instrumental: record.instrumental, plainLyrics: record.plainLyrics, syncedLyrics: record.syncedLyrics
        )
        return record
    }

    /// Writes timed lyrics into the folder as "Artist - Title.lrc", unless a file of that name is
    /// already there (the person's own is never replaced). True when a file was written.
    @discardableResult
    public static func save(_ record: LRCLIBRecord, title: String, artist: String, in folder: URL, fileManager: FileManager = .default) -> Bool {
        guard let synced = record.syncedLyrics, !synced.isEmpty else { return false }
        let url = folder.appendingPathComponent(fileName(title: title, artist: artist))
        guard !fileManager.fileExists(atPath: url.path) else { return false }
        var header = ""
        if !title.isEmpty { header += "[ti:\(title.replacingOccurrences(of: "\n", with: " "))]\n" }
        if !artist.isEmpty { header += "[ar:\(artist.replacingOccurrences(of: "\n", with: " "))]\n" }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try (header + synced + "\n").write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }
}
