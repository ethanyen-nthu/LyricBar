import Foundation

/// A song as LRCLIB (https://lrclib.net) returns it.
public struct LRCLIBRecord: Codable, Equatable, Sendable, Identifiable {
    public let id: Int
    public let trackName: String?
    public let artistName: String?
    public let albumName: String?
    public let duration: Double?
    public let instrumental: Bool?
    public let plainLyrics: String?
    public let syncedLyrics: String?

    public var hasSynced: Bool { !(syncedLyrics ?? "").isEmpty }

    public var hasContent: Bool {
        instrumental == true || hasSynced || !(plainLyrics ?? "").isEmpty
    }
}

public enum LyricsError: Error, LocalizedError {
    case http(Int)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .http(let code): return "Lyrics server returned HTTP \(code)"
        case .invalidResponse: return "Unexpected response from lyrics server"
        }
    }
}

/// What we know about the song that is playing.
public struct TrackQuery: Sendable, Hashable {
    public var title: String
    public var artist: String
    public var album: String
    public var duration: TimeInterval

    public init(title: String, artist: String, album: String, duration: TimeInterval) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
    }

    /// Spotify titles often carry "(feat. X)" or "- Remastered 2011" and
    /// artists are comma-joined; lyric databases usually don't. Chinese and Japanese
    /// titles use full-width brackets, and artists can be joined with 、 or /.
    public func cleaned() -> TrackQuery {
        var t = title
        t = t.replacingOccurrences(of: "\\s*[\\(\\[（【][^\\)\\]）】]*[\\)\\]）】]", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+-\\s+.*$", with: "", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { t = title }

        var a = artist
        for separator in [",", "，", "、", " & ", " / ", ";", "；", " feat. ", " ft. "] {
            if let first = a.components(separatedBy: separator).first, first != a {
                a = first
            }
        }
        a = a.trimmingCharacters(in: .whitespaces)
        if a.isEmpty { a = artist }

        return TrackQuery(title: t, artist: a, album: album, duration: duration)
    }

    /// The same song with its title and artist converted between Traditional and
    /// Simplified Chinese. LRCLIB stores whatever script the uploader used, and its
    /// search needs an exact script match, so Spotify's 說好不哭 never finds 说好不哭.
    /// Empty when the text has no Chinese characters.
    public func scriptVariants() -> [TrackQuery] {
        guard ChineseScript.containsHan(title) || ChineseScript.containsHan(artist) else { return [] }
        var out: [TrackQuery] = []
        for direction in [ChineseScript.Direction.toSimplified, .toTraditional] {
            let variant = TrackQuery(
                title: ChineseScript.convert(title, direction),
                artist: ChineseScript.convert(artist, direction),
                album: ChineseScript.convert(album, direction),
                duration: duration
            )
            if variant != self { out.append(variant) }
        }
        return out
    }
}

/// Traditional/Simplified Chinese conversion, character by character (ICU's
/// Hant-Hans transforms). Good enough for looking a song up; not for display.
public enum ChineseScript {
    public enum Direction: Sendable {
        case toSimplified, toTraditional
    }

    public static func containsHan(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) || (0xF900...0xFAFF).contains($0.value) }
    }

    public static func convert(_ text: String, _ direction: Direction) -> String {
        guard containsHan(text) else { return text }
        let id = direction == .toSimplified ? "Hant-Hans" : "Hans-Hant"
        return text.applyingTransform(StringTransform(id), reverse: false) ?? text
    }

    /// A key that is the same for the Traditional and Simplified spelling of a title or
    /// artist, ignoring case, spaces, punctuation and anything in brackets.
    public static func matchKey(_ text: String) -> String {
        var t = text.replacingOccurrences(
            of: "\\s*[\\(\\[（【][^\\)\\]）】]*[\\)\\]）】]", with: "", options: .regularExpression)
        t = convert(t, .toSimplified).lowercased()
        return String(t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}

public struct LRCLIBClient: Sendable {
    public static let baseURL = URL(string: "https://lrclib.net/api")!
    public var userAgent: String

    public init(userAgent: String = "LyricBar/1.0 (https://github.com/ethanyen-nthu/LyricBar)") {
        self.userAgent = userAgent
    }

    private func request(_ path: String, _ items: [URLQueryItem]) async throws -> (Data, Int) {
        guard var comps = URLComponents(url: Self.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw LyricsError.invalidResponse
        }
        comps.queryItems = items
        // URLComponents leaves "+" alone, but servers read it as a space.
        comps.percentEncodedQuery = comps.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = comps.url else { throw LyricsError.invalidResponse }

        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw LyricsError.invalidResponse }
        return (data, http.statusCode)
    }

    /// Exact lookup by title, artist, album and duration.
    public func get(_ q: TrackQuery) async throws -> LRCLIBRecord? {
        let (data, status) = try await request("get", [
            URLQueryItem(name: "track_name", value: q.title),
            URLQueryItem(name: "artist_name", value: q.artist),
            URLQueryItem(name: "album_name", value: q.album),
            URLQueryItem(name: "duration", value: String(Int(q.duration.rounded()))),
        ])
        if status == 200 { return try JSONDecoder().decode(LRCLIBRecord.self, from: data) }
        if (400...499).contains(status) { return nil }
        throw LyricsError.http(status)
    }

    /// Fuzzy search, used as a fallback and for manual lookups.
    public func search(title: String? = nil, artist: String? = nil, query: String? = nil) async throws -> [LRCLIBRecord] {
        var items: [URLQueryItem] = []
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if let title, !title.isEmpty { items.append(URLQueryItem(name: "track_name", value: title)) }
        if let artist, !artist.isEmpty { items.append(URLQueryItem(name: "artist_name", value: artist)) }
        guard !items.isEmpty else { return [] }

        let (data, status) = try await request("search", items)
        if status == 200 { return try JSONDecoder().decode([LRCLIBRecord].self, from: data) }
        if (400...499).contains(status) { return [] }
        throw LyricsError.http(status)
    }
}

public struct LyricsProvider: Sendable {
    public let client: LRCLIBClient

    public init(client: LRCLIBClient = LRCLIBClient()) {
        self.client = client
    }

    /// Finds the best record for a track. In order: an exact lookup and a search for
    /// the track as Spotify names it, then with a cleaned-up title and artist, then in
    /// the other Chinese script; finally searches that ignore the artist, which only
    /// accept a result that is plainly the same recording.
    public func fetch(_ query: TrackQuery) async throws -> LRCLIBRecord? {
        let cleaned = query.cleaned()
        var variants: [TrackQuery] = []
        for candidate in [query, cleaned] + cleaned.scriptVariants() + query.scriptVariants() where !variants.contains(candidate) {
            variants.append(candidate)
        }

        for variant in variants {
            try Task.checkCancellation()
            if let record = try await client.get(variant), record.hasContent {
                return record
            }
            let results = try await client.search(title: variant.title, artist: variant.artist)
            if let best = Self.pickBest(results, for: variant) {
                return best
            }
        }

        // Last resort: the artist may be spelled differently ("Eric Chou" and 周興哲), or missing.
        var looseTried = Set<String>()
        for variant in variants {
            let searches: [(title: String?, text: String?)] = [
                (variant.title, nil),
                (nil, "\(variant.title) \(variant.artist)"),
            ]
            for search in searches {
                let key = "\(search.title ?? "")|\(search.text ?? "")"
                guard looseTried.insert(key).inserted else { continue }
                try Task.checkCancellation()
                let results = try await client.search(title: search.title, query: search.text)
                if let best = Self.pickSameRecording(results, for: variant) {
                    return best
                }
            }
        }
        return nil
    }

    /// Accepts a search result only when the title is the same song (in either Chinese
    /// script, ignoring brackets) and the length agrees: within 4 s when the artist also
    /// matches, within 1.5 s when it doesn't. Wrong lyrics are worse than none.
    static func pickSameRecording(_ records: [LRCLIBRecord], for q: TrackQuery) -> LRCLIBRecord? {
        guard q.duration > 0 else { return nil }
        let wantTitle = ChineseScript.matchKey(q.title)
        let wantArtist = ChineseScript.matchKey(q.artist)
        guard !wantTitle.isEmpty else { return nil }

        var best: (record: LRCLIBRecord, score: Double)?
        for record in records where record.hasContent {
            guard let duration = record.duration else { continue }
            let haveTitle = ChineseScript.matchKey(record.trackName ?? "")
            guard haveTitle == wantTitle else { continue }
            let haveArtist = ChineseScript.matchKey(record.artistName ?? "")
            let sameArtist = !wantArtist.isEmpty && !haveArtist.isEmpty
                && (haveArtist.contains(wantArtist) || wantArtist.contains(haveArtist))
            let diff = abs(duration - q.duration)
            guard diff <= (sameArtist ? 4 : 1.5) else { continue }
            let score = diff + (record.hasSynced ? 0 : 10) + (sameArtist ? 0 : 2)
            if best == nil || score < best!.score { best = (record, score) }
        }
        return best?.record
    }

    private struct Scored {
        let record: LRCLIBRecord
        let score: Double
    }

    /// Prefers synced lyrics whose duration is closest to the playing track.
    static func pickBest(_ records: [LRCLIBRecord], for q: TrackQuery, tolerance: Double = 4) -> LRCLIBRecord? {
        var scored: [Scored] = []
        for record in records where record.hasContent {
            let diff: Double
            if let d = record.duration, q.duration > 0 {
                diff = abs(d - q.duration)
            } else {
                diff = 3
            }
            guard diff <= tolerance else { continue }
            scored.append(Scored(record: record, score: diff + (record.hasSynced ? 0 : 10)))
        }
        return scored.min(by: { $0.score < $1.score })?.record
    }
}
