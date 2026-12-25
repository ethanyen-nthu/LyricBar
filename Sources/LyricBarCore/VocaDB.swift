// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Lyrics from VocaDB, a community database of Vocaloid and other voice-synthesizer songs, through its public API (no account
/// or key). They are text only, so it is asked when nothing else has the song, and the song itself gives the time of the words.
public struct VocaDBSource: Sendable {
    public typealias Fetch = @Sendable (URLRequest) async throws -> Data
    public static let recordID = -4
    private let fetch: Fetch

    public init(fetch: @escaping Fetch = AppleSongNames.liveFetch) { self.fetch = fetch }

    struct Answer: Decodable {
        struct Song: Decodable {
            struct Lyrics: Decodable {
                let translationType: String?
                let value: String?
            }
            let name: String?
            let additionalNames: String?
            let artistString: String?
            let lengthSeconds: Double?
            let lyrics: [Lyrics]?
        }
        let items: [Song]
    }

    public func find(_ query: TrackQuery, isVideo: Bool) async -> LRCLIBRecord? {
        let plain = query.cleaned()
        for title in [plain.title, plain.cjkHead()?.title ?? ""] where title.count >= 2 {
            guard let data = try? await fetch(Self.request(title: title)) else { return nil }
            if let found = Self.pick(from: data, title: title, for: plain, isVideo: isVideo) { return found }
        }
        return nil
    }

    static func request(title: String) -> URLRequest {
        var parts = URLComponents(string: "https://vocadb.net/api/songs")!
        parts.queryItems = [
            URLQueryItem(name: "query", value: title), URLQueryItem(name: "nameMatchMode", value: "Exact"), URLQueryItem(name: "maxResults", value: "10"),
            URLQueryItem(name: "sort", value: "RatingScore"), URLQueryItem(name: "fields", value: "Lyrics,AdditionalNames"),
        ]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: parts.url!)
        request.timeoutInterval = 8
        request.setValue("LyricBar/1.0 (https://github.com/ethanyen-nthu/LyricBar)", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// The song of this name whose singer or maker is the one playing, at about the right length. The name alone is not enough:
    /// ordinary songs share theirs with songs in this database.
    static func pick(from data: Data, title: String, for query: TrackQuery, isVideo: Bool) -> LRCLIBRecord? {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        let wanted = ChineseScript.matchKey(title), artist = ChineseScript.matchKey(query.artist)
        guard !wanted.isEmpty, artist.count >= 2 else { return nil }
        for song in answer.items {
            let names = [song.name ?? ""] + (song.additionalNames ?? "").components(separatedBy: ", ")
            guard names.contains(where: { ChineseScript.matchKey($0) == wanted }), let length = song.lengthSeconds, length > 0 else { continue }
            let singers = (song.artistString ?? "").components(separatedBy: CharacterSet(charactersIn: ",;")).flatMap { $0.components(separatedBy: "feat.") }
                .map { ChineseScript.matchKey($0) }.filter { $0.count >= 2 }
            guard singers.contains(where: { $0 == artist || (min($0.count, artist.count) >= 3 && ($0.contains(artist) || artist.contains($0))) }) else { continue }
            guard abs(length - query.duration) <= (isVideo ? 15 : 4) else { continue }
            guard let text = song.lyrics?.first(where: { $0.translationType == "Original" })?.value, TextLyrics.lines(in: text).count >= 8 else { continue }
            return LRCLIBRecord(id: recordID, trackName: song.name, artistName: song.artistString, albumName: nil, duration: length, plainLyrics: text, syncedLyrics: nil)
        }
        return nil
    }
}
