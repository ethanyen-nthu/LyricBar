// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// A second place to look for timed lyrics, used only when the person turns it on and
/// LRCLIB had none. NetEase Cloud Music has a large catalogue of Chinese songs.
public protocol FallbackLyricsSource: Sendable {
    var name: String { get }
    /// Timed lyrics for the song, or nil. Never throws: a service that is down or changed
    /// simply has nothing to add.
    func find(_ query: TrackQuery) async -> LRCLIBRecord?
    /// True when the lyrics it gives carry the time of every word, not only of every line.
    var givesWordTiming: Bool { get }
}

public extension FallbackLyricsSource {
    var givesWordTiming: Bool { false }
}

/// NetEase Cloud Music's public web endpoints (unofficial, so every answer is checked and
/// any surprise means "nothing found").
public struct NetEaseSource: FallbackLyricsSource {
    public struct Candidate: Equatable, Sendable {
        public var id: Int
        public var title: String
        public var artists: [String]
        public var seconds: Double
    }

    public typealias Fetch = @Sendable (URLRequest) async throws -> Data

    public let name = "NetEase"
    private let fetch: Fetch

    public init(fetch: @escaping Fetch = NetEaseSource.liveFetch) {
        self.fetch = fetch
    }

    public static let liveFetch: Fetch = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count < 2_000_000 else {
            throw LyricsError.invalidResponse
        }
        return data
    }

    // MARK: Lookup

    public func find(_ query: TrackQuery) async -> LRCLIBRecord? {
        guard query.duration > 0, !query.title.isEmpty else { return nil }
        do {
            let searchText = [query.title, query.artist].filter { !$0.isEmpty }.joined(separator: " ")
            let found = Self.parseSearch(try await fetch(Self.searchRequest(searchText)))
            // The closest few; each costs one more request.
            for candidate in Self.pick(found, for: query).prefix(3) {
                let text = try await fetch(Self.lyricRequest(id: candidate.id))
                guard let lrc = Self.parseLyric(text) else { continue }
                return LRCLIBRecord(
                    id: -candidate.id,
                    trackName: candidate.title,
                    artistName: candidate.artists.joined(separator: ", "),
                    albumName: nil,
                    // The length NetEase's copy was timed against is not published, so none is
                    // claimed: a made-up one would only trigger pointless re-checks.
                    duration: nil,
                    instrumental: false,
                    plainLyrics: nil,
                    syncedLyrics: lrc
                )
            }
        } catch {
            return nil
        }
        return nil
    }

    // MARK: Requests

    static func searchRequest(_ text: String) -> URLRequest {
        var request = baseRequest("https://music.163.com/api/search/pc")
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "s", value: text),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "offset", value: "0"),
            URLQueryItem(name: "limit", value: "8"),
        ]
        request.httpBody = form.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
            .data(using: .utf8)
        return request
    }

    static func lyricRequest(id: Int) -> URLRequest {
        baseRequest("https://music.163.com/api/song/lyric?id=\(id)&lv=-1&kv=-1&tv=-1")
    }

    private static func baseRequest(_ url: String) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("https://music.163.com", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        return request
    }

    // MARK: Reading answers

    private struct SearchAnswer: Decodable {
        struct Result: Decodable {
            struct Song: Decodable {
                struct Name: Decodable { let name: String? }
                let id: Int
                let name: String
                let artists: [Name]?
                let duration: Int?
            }
            let songs: [Song]?
        }
        let result: Result?
    }

    public static func parseSearch(_ data: Data) -> [Candidate] {
        guard let answer = try? JSONDecoder().decode(SearchAnswer.self, from: data) else { return [] }
        return (answer.result?.songs ?? []).compactMap { song in
            guard let ms = song.duration, ms > 0 else { return nil }
            return Candidate(
                id: song.id,
                title: song.name,
                artists: (song.artists ?? []).compactMap(\.name),
                seconds: Double(ms) / 1000
            )
        }
    }

    private struct LyricAnswer: Decodable {
        struct Part: Decodable { let lyric: String? }
        let lrc: Part?
    }

    /// The timed lyrics in a lyric answer, with credit lines (lyricist, composer…) at the
    /// top removed. Nil when there are too few timed lines to be a song (NetEase marks
    /// instrumentals with a single line).
    public static func parseLyric(_ data: Data) -> String? {
        guard let answer = try? JSONDecoder().decode(LyricAnswer.self, from: data),
              let text = answer.lrc?.lyric, !text.isEmpty
        else { return nil }
        let credit = try? NSRegularExpression(
            pattern: #"^\s*(作词|作曲|编曲|制作人?|监制|词|曲|混音|母带|录音|吉他|贝斯|鼓|和声|出品|发行|Lyrics?|Words|Composer|Music|Arranger|Producer)\s*[:：]"#,
            options: [.caseInsensitive]
        )
        var kept: [String] = []
        for (index, line) in text.split(whereSeparator: { $0.isNewline }).enumerated() {
            let row = String(line)
            if index < 12, let credit {
                let body = LRC.parse(row).first?.text ?? ""
                if credit.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)) != nil { continue }
            }
            kept.append(row)
        }
        let joined = kept.joined(separator: "\n")
        return LRC.parse(joined).filter({ !$0.text.isEmpty }).count >= 3 ? joined : nil
    }

    // MARK: Choosing

    /// Songs that are plainly the one playing: the same title (in either Chinese script,
    /// ignoring brackets), an artist in common, and a length within a few seconds. Closest
    /// length first. Wrong lyrics are worse than none.
    public static func pick(_ candidates: [Candidate], for q: TrackQuery) -> [Candidate] {
        let wantTitle = ChineseScript.matchKey(q.title)
        let wantArtist = ChineseScript.matchKey(q.artist)
        guard !wantTitle.isEmpty, q.duration > 0 else { return [] }
        let allowance = max(4, min(10, q.duration * 0.04))

        return candidates
            .filter { candidate in
                guard ChineseScript.matchKey(candidate.title) == wantTitle else { return false }
                guard abs(candidate.seconds - q.duration) <= allowance else { return false }
                if wantArtist.isEmpty { return true }
                return candidate.artists.contains { artist in
                    let have = ChineseScript.matchKey(artist)
                    return !have.isEmpty && (have.contains(wantArtist) || wantArtist.contains(have))
                }
            }
            .sorted { abs($0.seconds - q.duration) < abs($1.seconds - q.duration) }
    }
}
