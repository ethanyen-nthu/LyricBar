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
    /// artists are comma-joined; lyric databases usually don't.
    public func cleaned() -> TrackQuery {
        var t = title
        t = t.replacingOccurrences(of: "\\s*[\\(\\[][^\\)\\]]*[\\)\\]]", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+-\\s+.*$", with: "", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { t = title }

        var a = artist
        if let first = a.components(separatedBy: ",").first {
            a = first
        }
        if let first = a.components(separatedBy: " & ").first {
            a = first
        }
        a = a.trimmingCharacters(in: .whitespaces)
        if a.isEmpty { a = artist }

        return TrackQuery(title: t, artist: a, album: album, duration: duration)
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

    /// Finds the best record for a track: exact lookup first, then search,
    /// then the same again with a cleaned-up title/artist.
    public func fetch(_ query: TrackQuery) async throws -> LRCLIBRecord? {
        var tried = Set<TrackQuery>()
        for variant in [query, query.cleaned()] {
            guard tried.insert(variant).inserted else { continue }
            try Task.checkCancellation()
            if let record = try await client.get(variant), record.hasContent {
                return record
            }
            let results = try await client.search(title: variant.title, artist: variant.artist)
            if let best = Self.pickBest(results, for: variant) {
                return best
            }
        }
        return nil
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
