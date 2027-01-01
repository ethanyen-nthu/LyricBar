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

    func fetchAnswer(_ request: URLRequest) async throws -> Data { try await fetch(request) }

    public init(fetch: @escaping Fetch = AppleSongNames.liveFetch) { self.fetch = fetch }

    public static let liveFetch: Fetch = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count < 1_000_000 else { throw LyricsError.invalidResponse }
        return data
    }

    struct Answer: Decodable {
        struct Song: Decodable {
            let trackId: Int?
            let primaryGenreName: String?
            let trackName: String?
            let artistName: String?
            let trackTimeMillis: Double?
        }
        let results: [Song]
    }

    public func names(for query: TrackQuery, isVideo: Bool) async -> [TrackQuery] {
        guard !query.title.isEmpty, let data = try? await fetch(Self.request(for: query)) else { return [] }
        var names = Self.pick(from: data, for: query, isVideo: isVideo)
        // The American store writes Chinese, Japanese and Korean songs in English, and the lyrics mostly go by the names
        // they have at home.
        if let (id, country) = Self.home(in: data, for: query, isVideo: isVideo), let there = try? await fetch(Self.lookup(id, country: country)),
           let answer = try? JSONDecoder().decode(Answer.self, from: there), let song = answer.results.first, let title = song.trackName, let artist = song.artistName {
            let named = TrackQuery(title: title, artist: artist, album: "", duration: Self.length(of: song, for: query, isVideo: isVideo)).cleaned()
            if !Self.isSame(named, query.cleaned()), !names.contains(where: { Self.isSame($0, named) }) { names.append(named) }
        }
        if names.isEmpty, Self.store(for: query) != "us", let there = try? await fetch(Self.request(for: query, country: Self.store(for: query))) {
            names = Self.pick(from: there, for: query, isVideo: isVideo)
        }
        return names
    }

    /// What could be a singer's name in the title of a long video ("Lantern Hours Greatest Hits 2026 | 2 Hours"): the parts between
    /// its marks without the words such titles are made of. Chinese and Latin names stand on their own.
    public static func possibleSingers(in title: String) -> [String] {
        var text = " " + title.precomposedStringWithCompatibilityMapping + " "
        let noise = #"(?i)\b(the|very|best|of|greatest|hits?|full|album|albums|playlist|play list|mix|mixtape|compilation|collection|nonstop|non-stop|medley|songs?|music|top|popular|chill|relaxing|\d+ ?hours?|\d+ ?hrs?|\d+ ?minutes?|\d+ ?mins?|lyrics?|lyric|video|audio|official|live|concert|hd|hq|4k|vol|volume|and|\d+)\b|精選集?|精选集?|合集|合輯|合辑|歌單|歌单|歌曲|好聽|好听|經典|经典|金曲|情歌|老歌|流行|最|動態歌詞|动态歌词|歌詞|歌词|串燒|串烧|連播|连播|連續播放|连续播放|無廣告|无广告|必聽|必听|熱門|热门|首|小時|小时|分鐘|分钟|演唱會|演唱会|現場|现场|音樂|音乐|的|メドレー|作業用|BGM|人気|曲|まとめ|노래|모음|플레이리스트|연속|재생|히트|메들리"#
        if let pattern = try? NSRegularExpression(pattern: noise) {
            text = pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "|")
        }
        var out: [String] = []
        func add(_ part: String) {
            let name = part.trimmingCharacters(in: .whitespaces)
            guard name.count >= 2, name.count <= 30, name.contains(where: \.isLetter), !out.contains(name) else { return }
            out.append(name)
        }
        for part in text.components(separatedBy: CharacterSet(charactersIn: "|/\\-–—_:：,，、.。!！?？~～&+#♪♫★☆·・•()（）[]【】《》「」『』\"“”'")) {
            // Where the writing changes a name ends: "周杰倫 Jay Chou".
            var piece = "", wasWide: Bool?
            for character in part {
                if character.isLetter || character.isNumber {
                    let isWide = (character.unicodeScalars.first?.value ?? 0) >= 0x1100
                    if let before = wasWide, before != isWide { add(piece); piece = "" }
                    wasWide = isWide
                } else if character == " ", wasWide == true {
                    add(piece)
                    piece = ""
                    continue
                }
                piece.append(character)
            }
            add(piece)
        }
        return Array(out.prefix(5))
    }

    /// The names of somebody's songs, the best known first.
    public func songs(by artist: String) async -> [String] {
        let asked = TrackQuery(title: artist, artist: artist, album: "", duration: 0)
        var parts = URLComponents(string: "https://itunes.apple.com/search")!
        parts.queryItems = [
            URLQueryItem(name: "term", value: artist), URLQueryItem(name: "entity", value: "song"), URLQueryItem(name: "attribute", value: "artistTerm"),
            URLQueryItem(name: "limit", value: "100"), URLQueryItem(name: "country", value: Self.store(for: asked)),
        ]
        guard artist.count >= 2, let url = parts.url, let data = try? await fetch(URLRequest(url: url, timeoutInterval: 10)) else { return [] }
        return Self.songs(from: data, by: artist)
    }

    static func songs(from data: Data, by artist: String) -> [String] {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return [] }
        var out: [String] = [], seen = Set<String>()
        for song in answer.results {
            guard let title = song.trackName, let singer = song.artistName, ChineseScript.matchKey(singer).contains(ChineseScript.matchKey(artist)),
                  case let plain = TrackQuery(title: title, artist: singer, album: "", duration: 0).cleaned().title, !plain.isEmpty, seen.insert(ChineseScript.matchKey(plain)).inserted else { continue }
            out.append(plain)
        }
        return out
    }

    /// The length to look for: a video's own says little when the song is some seconds shorter, and the sources know the song by its own.
    private static func length(of song: Answer.Song, for query: TrackQuery, isVideo: Bool) -> Double {
        guard isVideo, let length = song.trackTimeMillis.map({ $0 / 1000 }), abs(length - query.duration) > 2 else { return query.duration }
        return length
    }

    private static func isSame(_ a: TrackQuery, _ b: TrackQuery) -> Bool {
        ChineseScript.matchKey(a.title) == ChineseScript.matchKey(b.title) && ChineseScript.matchKey(a.artist) == ChineseScript.matchKey(b.artist)
    }

    /// The number of the song asked about and the store of where it comes from, when that is not the American one.
    static func home(in data: Data, for query: TrackQuery, isVideo: Bool) -> (id: Int, country: String)? {
        guard store(for: query) == "us", let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        for (i, song) in answer.results.enumerated() where fits(song, at: i, query, isVideo: isVideo) {
            guard let id = song.trackId, let genre = song.primaryGenreName?.lowercased() else { continue }
            if ["mandopop", "c-pop", "chinese", "taiwan"].contains(where: genre.contains) { return (id, "tw") }
            if ["cantopop", "hk-pop"].contains(where: genre.contains) { return (id, "hk") }
            if ["j-pop", "anime", "enka", "kayokyoku", "japan"].contains(where: genre.contains) { return (id, "jp") }
            if ["k-pop", "korean", "trot"].contains(where: genre.contains) { return (id, "kr") }
        }
        return nil
    }

    static func lookup(_ id: Int, country: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://itunes.apple.com/lookup?id=\(id)&country=\(country)")!)
        request.timeoutInterval = 6
        request.setValue("LyricBar/1.0 (https://github.com/ethanyen-nthu/LyricBar)", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Whether an answer is plainly the song asked about: the same title and length, or the very first answer when it
    /// is as long to the second (its title may be a translation). A video is seldom as long as the song, so for one the
    /// title has to be the same, or to start or end the other when the length is the same to the second.
    static func fits(_ song: Answer.Song, at place: Int, _ query: TrackQuery, isVideo: Bool) -> Bool {
        guard let name = song.trackName, let by = song.artistName, let length = song.trackTimeMillis.map({ $0 / 1000 }) else { return false }
        let title = ChineseScript.matchKey(query.cleaned().title)
        let key = ChineseScript.matchKey(TrackQuery(title: name, artist: by, album: "", duration: query.duration).cleaned().title)
        let gap = abs(length - query.duration), sameTitle = !title.isEmpty && key == title
        let isFirst = place == 0 && gap <= 1.5 && query.duration > 0
        guard isVideo else { return (sameTitle && gap <= 3) || isFirst }
        if sameTitle, length <= query.duration + 5, length >= query.duration * 0.55 { return true }
        let short = title.count < key.count ? title : key, long = title.count < key.count ? key : title
        return isFirst && short.count >= 4 && (long.hasPrefix(short) || long.hasSuffix(short))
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

    /// At most two names that differ from the one asked about, from songs that are plainly this one.
    static func pick(from data: Data, for query: TrackQuery, isVideo: Bool) -> [TrackQuery] {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return [] }
        let plain = query.cleaned()
        var out: [TrackQuery] = []
        for (i, song) in answer.results.enumerated() where fits(song, at: i, query, isVideo: isVideo) {
            guard let name = song.trackName, let by = song.artistName else { continue }
            let named = TrackQuery(title: name, artist: by, album: "", duration: length(of: song, for: query, isVideo: isVideo)).cleaned()
            guard !isSame(named, plain), !out.contains(where: { isSame($0, named) }) else { continue }
            out.append(named)
            if out.count == 2 { break }
        }
        return out
    }
}
