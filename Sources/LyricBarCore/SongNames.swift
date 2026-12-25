// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Other names a song goes by.
public protocol SongNameSource: Sendable {
    func names(for query: TrackQuery, isVideo: Bool) async -> [TrackQuery]
}

/// The names a song has on Apple Music, from Apple's public search (no account or key).
///
/// A Korean chart calls the group 리센느 and the lyrics sources know it as RESCENE; the search finds the song by either
/// name and gives the one used abroad.
public struct AppleSongNames: SongNameSource {
    public typealias Fetch = @Sendable (URLRequest) async throws -> Data
    private let fetch: Fetch

    public init(fetch: @escaping Fetch = AppleSongNames.liveFetch) { self.fetch = fetch }

    public static let liveFetch: Fetch = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count < 1_000_000 else { throw LyricsError.invalidResponse }
        return data
    }

    struct Answer: Decodable {
        struct Song: Decodable {
            let trackName: String?
            let artistName: String?
            let trackTimeMillis: Double?
        }
        let results: [Song]
    }

    public func names(for query: TrackQuery, isVideo: Bool) async -> [TrackQuery] {
        guard !query.title.isEmpty, let data = try? await fetch(Self.request(for: query)) else { return [] }
        return Self.pick(from: data, for: query, isVideo: isVideo)
    }

    /// How long the song in a music video is on Apple Music: the video has a scene before it or a longer end, and the
    /// other sources know the song by its own length. Nil without a song of the same name by the same artist.
    public func studioLength(for query: TrackQuery) async -> Double? {
        guard !query.title.isEmpty else { return nil }
        let home = Self.store(for: query)
        // Songs in Chinese characters can be Hong Kong's, or Japanese.
        for country in home == "tw" ? ["tw", "hk", "jp"] : home == "us" ? ["us"] : [home, "us"] {
            guard let data = try? await fetch(Self.request(for: query, country: country)) else { continue }
            if let length = Self.studioLength(from: data, for: query) { return length }
        }
        return nil
    }

    static func studioLength(from data: Data, for query: TrackQuery) -> Double? {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        let plain = query.cleaned()
        let title = ChineseScript.matchKey(plain.title), artist = ChineseScript.matchKey(plain.artist)
        guard !title.isEmpty, artist.count >= 2 else { return nil }
        for song in answer.results {
            guard let name = song.trackName, let by = song.artistName, let length = song.trackTimeMillis.map({ $0 / 1000 }) else { continue }
            let named = TrackQuery(title: name, artist: by, album: "", duration: 0).cleaned()
            let byKey = ChineseScript.matchKey(named.artist)
            guard ChineseScript.matchKey(named.title) == title, byKey.count >= 2, byKey.contains(artist) || artist.contains(byKey) else { continue }
            // As long as the video is what was asked about already.
            if length >= 60, length <= query.duration - 4, length >= query.duration * 0.6 { return length }
        }
        return nil
    }

    /// The store that sells the songs written in this script. The American one lacks many songs from Asia.
    static func store(for query: TrackQuery) -> String {
        let text = (query.title + query.artist).unicodeScalars
        if text.contains(where: { (0xAC00...0xD7AF).contains($0.value) }) { return "kr" }
        if text.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "jp" }
        return text.contains { (0x3400...0x9FFF).contains($0.value) } ? "tw" : "us"
    }

    static func request(for query: TrackQuery, country: String = "us") -> URLRequest {
        let plain = query.cleaned()
        var parts = URLComponents(string: "https://itunes.apple.com/search")!
        parts.queryItems = [
            URLQueryItem(name: "term", value: "\(plain.artist) \(plain.title)".trimmingCharacters(in: .whitespaces)),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "limit", value: "8"),
        ]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: parts.url!)
        request.timeoutInterval = 6
        request.setValue("LyricBar/1.0 (https://github.com/ethanyen-nthu/LyricBar)", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// At most two names that differ from the one asked about, from songs that are plainly this one: the same title
    /// and length, or the very first answer when it is as long to the second (its title may be a translation). A video
    /// is seldom as long as the song, so for one the title or the artist has to be the same.
    static func pick(from data: Data, for query: TrackQuery, isVideo: Bool) -> [TrackQuery] {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return [] }
        let plain = query.cleaned()
        let title = ChineseScript.matchKey(plain.title), artist = ChineseScript.matchKey(plain.artist)
        var out: [TrackQuery] = []
        for (i, song) in answer.results.enumerated() {
            guard let name = song.trackName, let by = song.artistName, let length = song.trackTimeMillis.map({ $0 / 1000 }) else { continue }
            let named = TrackQuery(title: name, artist: by, album: "", duration: query.duration).cleaned()
            let key = ChineseScript.matchKey(named.title), byKey = ChineseScript.matchKey(named.artist)
            let gap = abs(length - query.duration)
            let sameTitle = !title.isEmpty && key == title
            let fits = isVideo
                ? sameTitle && length <= query.duration + 5 && length >= query.duration * 0.55
                : (sameTitle && gap <= 3) || (i == 0 && gap <= 1.5 && query.duration > 0)
            guard fits, !(key == title && byKey == artist) else { continue }
            guard !out.contains(where: { ChineseScript.matchKey($0.title) == key && ChineseScript.matchKey($0.artist) == byKey }) else { continue }
            out.append(named)
            if out.count == 2 { break }
        }
        return out
    }
}
