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
        if record.instrumental == true {
            return Lyrics(lines: [], kind: .synced, isInstrumental: true)
        }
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
