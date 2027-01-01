// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

public enum LyricsKind: String, Codable, Sendable {
    case synced
    case estimated
}

public struct Lyrics: Equatable, Sendable {
    public var lines: [LyricLine]
    public var kind: LyricsKind
    public var isInstrumental: Bool

    /// Turns a raw LRCLIB record into displayable lyrics. Returns nil when the
    /// record has nothing usable under the current settings.
    public static func make(from record: LRCLIBRecord, duration: TimeInterval, allowUnsynced: Bool) -> Lyrics? {
        if let synced = record.syncedLyrics, !synced.isEmpty {
            let lines = LRC.parse(synced)
            if !lines.isEmpty {
                return Lyrics(lines: lines, kind: .synced, isInstrumental: false)
            }
        }
        if allowUnsynced, let plain = record.plainLyrics, !plain.isEmpty {
            let length = duration > 0 ? duration : (record.duration ?? 0)
            let lines = LRC.estimate(fromPlain: plain, duration: length)
            if !lines.isEmpty {
                return Lyrics(lines: lines, kind: .estimated, isInstrumental: false)
            }
        }
        // The flag only counts when the record has no words at all: LRCLIB sometimes
        // marks a song with lyrics as instrumental.
        if record.instrumental == true, !record.hasPlainText, !record.hasSynced {
            return Lyrics(lines: [], kind: .synced, isInstrumental: true)
        }
        return nil
    }
}

/// On-disk cache of LRCLIB records, one JSON file per Spotify track ID.
public struct LyricsCache: Sendable {
    public let directory: URL

    public init(directory: URL? = nil) {
        let base = directory ?? FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LyricBar/lyrics", isDirectory: true)
        self.directory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    private func fileURL(_ key: String) -> URL {
        let safe = String(key.map { ($0.isASCII && ($0.isLetter || $0.isNumber)) ? $0 : "_" }.prefix(160))
        return directory.appendingPathComponent(safe + ".json")
    }

    public func load(key: String) -> LRCLIBRecord? {
        guard let data = try? Data(contentsOf: fileURL(key)) else { return nil }
        return try? JSONDecoder().decode(LRCLIBRecord.self, from: data)
    }

    /// How long ago this song's record was saved, or nil when nothing is saved.
    public func age(key: String, now: Date = Date()) -> TimeInterval? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL(key).path)
        guard let saved = attributes?[.modificationDate] as? Date else { return nil }
        return now.timeIntervalSince(saved)
    }

    /// A record with no timing is worth checking again after a while: LRCLIB may have
    /// gained a timed copy of the song since it was saved.
    public func isStale(key: String, record: LRCLIBRecord, maxAge: TimeInterval, now: Date = Date()) -> Bool {
        if record.hasSynced { return false }
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL(key).path)
        guard let saved = attributes?[.modificationDate] as? Date else { return false }
        return now.timeIntervalSince(saved) > maxAge
    }

    /// Drops every saved record that has no timed lyrics, so those songs are looked up
    /// again. Returns how many were removed.
    @discardableResult
    public func removeUnsynced() -> Int {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var removed = 0
        for url in urls where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let record = try? JSONDecoder().decode(LRCLIBRecord.self, from: data),
                  !record.hasSynced
            else { continue }
            if (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    /// The timed lyrics saved last, one for each song: what the person listens to is likely to come again somewhere.
    public func recent(limit: Int) -> [LRCLIBRecord] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? []
        let dated = urls.filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix("miss-") }
            .map { (url: $0, date: (try? $0.resourceValues(forKeys: keys))?.contentModificationDate ?? .distantPast) }
            .sorted { $0.date > $1.date }
        var out: [LRCLIBRecord] = [], seen = Set<String>()
        for (url, _) in dated.prefix(limit * 8) where out.count < limit {
            guard let data = try? Data(contentsOf: url), let record = try? JSONDecoder().decode(LRCLIBRecord.self, from: data), record.hasSynced,
                  let title = record.trackName, seen.insert(ChineseScript.matchKey(title)).inserted else { continue }
            out.append(record)
        }
        return out
    }

    // MARK: Songs with no lyrics anywhere

    private func missURL(_ key: String) -> URL { fileURL("miss-" + key) }

    /// Remembers that a lookup found nothing, so playing the song again doesn't ask the
    /// network again until `maxAge` has passed.
    public func saveMiss(key: String) {
        try? Data("{}".utf8).write(to: missURL(key), options: .atomic)
    }

    /// True when a lookup for this song came up empty less than `maxAge` ago.
    public func isRecentMiss(key: String, maxAge: TimeInterval, now: Date = Date()) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: missURL(key).path)
        guard let saved = attributes?[.modificationDate] as? Date else { return false }
        let age = now.timeIntervalSince(saved)
        return age >= 0 && age < maxAge
    }

    public func removeMiss(key: String) {
        try? FileManager.default.removeItem(at: missURL(key))
    }

    public func save(_ record: LRCLIBRecord, key: String) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        try? data.write(to: fileURL(key), options: .atomic)
    }

    public func remove(key: String) {
        try? FileManager.default.removeItem(at: fileURL(key))
    }

    public func clear() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in urls {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

public enum Romanizer {
    /// Latin transliteration for lines written in CJK, Cyrillic, Greek, Arabic,
    /// Hebrew, Thai, Indic scripts etc. Returns nil for lines that are already Latin.
    public static func romanize(_ text: String) -> String? {
        guard needsRomanization(text) else { return nil }
        guard let latin = text.applyingTransform(.toLatin, reverse: false) else { return nil }
        let trimmed = latin.trimmingCharacters(in: .whitespaces)
        return (trimmed.isEmpty || trimmed == text) ? nil : trimmed
    }

    static func needsRomanization(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (0x0370...0x1FFF).contains(v)      // Greek, Cyrillic, Hebrew, Arabic, Indic, Thai, ...
                || (0x2E80...0xD7FF).contains(v)      // CJK, kana, Hangul
                || (0xF900...0xFAFF).contains(v)      // CJK compatibility
                || (0xFF66...0xFFDC).contains(v)      // half-width kana / Hangul
        }
    }
}

/// Two lyric lines that each keep their own side, with the highlight on the one being
/// sung. Even-numbered lines go left and odd-numbered ones right, so when the song moves
/// on only the highlight changes, and the line that was just sung is replaced by the
/// one after next while the reader is looking at the other side.
public struct LinePair: Equatable, Sendable {
    public enum Focus: Equatable, Sendable { case neither, left, right }

    public var left: String
    public var right: String
    public var focus: Focus

    public init(left: String, right: String, focus: Focus) {
        self.left = left
        self.right = right
        self.focus = focus
    }

    /// `current` is the index of the line being sung, or nil before the first one.
    /// An empty line that is being sung shows as a note, and so does any other when `notes` is set.
    /// Nil when there are no lines.
    public static func make(texts: [String], current: Int?, notes: Bool = false) -> LinePair? {
        guard !texts.isEmpty else { return nil }
        let i = current ?? -1
        let currentIsLeft = i % 2 == 0          // -1 (before the first line) counts as the right
        let leftIndex = currentIsLeft ? i : i + 1
        let rightIndex = currentIsLeft ? i + 1 : i

        func text(_ index: Int) -> String {
            guard texts.indices.contains(index) else { return "" }
            let t = texts[index]
            return (index == i || notes) && t.isEmpty ? "\u{266A}" : t
        }
        let focus: Focus = current == nil ? .neither : (currentIsLeft ? .left : .right)
        return LinePair(left: text(leftIndex), right: text(rightIndex), focus: focus)
    }
}
