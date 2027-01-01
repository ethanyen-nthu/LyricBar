// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Kugou's lyric format (KRC): a lyric file where every word has its own start and length.
/// The service sends it scrambled with a fixed key and compressed; this reads it back into
/// the enhanced LRC text the rest of LyricBar already understands.
public enum KRC {
    private static let key: [UInt8] = [64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105]

    /// The text inside a downloaded KRC (given as base64), or nil when it is not one.
    public static func decode(base64: String) -> String? {
        guard let raw = Data(base64Encoded: base64), raw.count > 12,
              raw.prefix(4) == Data("krc1".utf8)
        else { return nil }
        var bytes = [UInt8](raw.dropFirst(4))
        for index in bytes.indices { bytes[index] ^= key[index % key.count] }
        // What is left is a zlib stream: a two byte header, the compressed data and a four byte
        // checksum. Apple's decompressor wants the compressed data alone; the whole stream is
        // tried second, in case a system version wants the wrapper.
        var attempts: [Data] = []
        if bytes.count > 6, bytes[0] & 0x0F == 8 { attempts.append(Data(bytes[2..<(bytes.count - 4)])) }
        attempts.append(Data(bytes))
        for attempt in attempts {
            guard let out = try? (attempt as NSData).decompressed(using: .zlib) else { continue }
            if let text = String(data: Data(referencing: out), encoding: .utf8) {
                return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
            }
        }
        return nil
    }

    private static let wordTag = try! NSRegularExpression(pattern: "<(\\d+),(\\d+),(-?\\d+)>")

    private static func stamp(_ ms: Int) -> String {
        let ms = max(0, ms)
        return String(format: "%02d:%02d.%02d", ms / 60_000, (ms % 60_000) / 1000, (ms % 1000) / 10)
    }

    /// Enhanced LRC (`[mm:ss.xx]<mm:ss.xx>word<mm:ss.xx>word`) from KRC text, with the credit
    /// lines (who wrote, produced or mixed the song) and the "Artist - Title" line some copies
    /// start with left out. Nil when fewer than three lines remain.
    public static func enhancedLRC(from krc: String, title: String = "", artist: String = "") -> String? {
        struct Row { var start: Int; var text: String; var lrc: String }
        var rows: [Row] = []
        for raw in krc.split(whereSeparator: { $0.isNewline }) {
            let line = String(raw)
            guard line.first == "[", let close = line.firstIndex(of: "]") else { continue }
            let head = line[line.index(after: line.startIndex)..<close].split(separator: ",", omittingEmptySubsequences: false)
            // Lines about the file ("[ti:…]") have no two numbers; they are skipped.
            guard head.count == 2, let start = Int(head[0]), Int(head[1]) != nil else { continue }
            let body = String(line[line.index(after: close)...])
            let ns = body as NSString
            let tags = wordTag.matches(in: body, range: NSRange(location: 0, length: ns.length))
            var text = ""
            var lrc = "[\(stamp(start))]"
            if tags.isEmpty {
                text = body.trimmingCharacters(in: .whitespaces)
                lrc += text
            } else {
                for (i, tag) in tags.enumerated() {
                    guard let offset = Int(ns.substring(with: tag.range(at: 1))) else { continue }
                    let from = tag.range.location + tag.range.length
                    let to = i + 1 < tags.count ? tags[i + 1].range.location : ns.length
                    let piece = ns.substring(with: NSRange(location: from, length: to - from))
                    text += piece
                    if !piece.isEmpty { lrc += "<\(stamp(start + offset))>" + piece }
                }
                text = text.trimmingCharacters(in: .whitespaces)
            }
            guard !text.isEmpty else { continue }
            rows.append(Row(start: start, text: text, lrc: lrc))
        }

        // Kugou holds thousands of machine-made covers ("一键翻唱") of popular songs, filed under the song's own
        // title and about as long as a music video. They say so on their first line. Their words are not
        // the recording that is playing, so a copy like that is no copy at all.
        if rows.prefix(3).contains(where: { isCoverNotice($0.text) }) { return nil }

        // Credits sit at the very top (and sometimes the very end). At the top, the run of lines
        // from the first one on is looked at: the title line, then lines that read "Label：Name"
        // (Kugou writes these with a full-width colon, which lyrics hardly ever use). At the end,
        // only the known credit labels count. A sung line with a colon in the middle stays.
        let titleKey = ChineseScript.matchKey(title)
        let artistKey = ChineseScript.matchKey(artist)
        var kept: [Row] = []
        var leading = true
        for (index, row) in rows.enumerated() {
            if leading {
                if index < 3, !titleKey.isEmpty {
                    let key = ChineseScript.matchKey(row.text)
                    if key.contains(titleKey), artistKey.isEmpty || key.contains(artistKey), key.count <= titleKey.count + artistKey.count + 4 { continue }
                    if isNameLine(row.text, titleKey: titleKey, artistKey: artistKey) { continue }
                }
                if index < 40, isCredit(row.text) || isLabelLine(row.text) { continue }
                // A short line right at the top that the credits follow is a heading too, whatever it
                // says ("李常超 - 十年人间" for a song filed as "盗墓笔记·十年人间"): lyrics are never
                // followed by a known credit label. Without this one line the whole credit run would count as sung.
                if index < 3, index + 1 < rows.count, isCredit(rows[index + 1].text) { continue }
                leading = false
            }
            if index >= rows.count - 6, isCredit(row.text) { continue }
            kept.append(row)
        }
        guard kept.count >= 3 else { return nil }
        return kept.map(\.lrc).joined(separator: "\n")
    }

    private static let credit = try! NSRegularExpression(
        pattern: #"^\s*(作词|作詞|作曲|编曲|編曲|制作人?|製作人?|监制|監製|词|曲|混音|母带|母帶|录音|錄音|吉他|吉他手|贝斯|鼓|和声|和聲|出品|发行|發行|版权|版權|未经|未經|原唱|企划|企劃|统筹|統籌|작사|작곡|편곡|프로듀서|Lyrics?|Words?|Written|Composed?|Composer|Music|Arranged?|Arranger|Produced|Producer|Remixed|Mixed|Mix|Mastered|Master|Recorded|Engineered|Programmed|Co-?produced|Executive|Publisher|Published|Vocals?|Guitars?|Bass|Drums|Keyboards?|Strings|Piano|Backing|Lyricist|ISRC|OP|SP|Label)\b[^:：]{0,40}[:：]"#,
        options: [.caseInsensitive]
    )

    /// "本歌曲翻唱由…提供": the line a machine-made cover puts first.
    static func isCoverNotice(_ text: String) -> Bool {
        let key = text.lowercased()
        return ["翻唱由", "一键翻唱", "一鍵翻唱", "翻自", "cover by", "covered by"].contains { key.contains($0) }
    }

    /// "Artist - Title" (either order, any dash) where each side is the artist or part of the title:
    /// the heading some copies start with when the title they know differs a little from ours.
    static func isNameLine(_ text: String, titleKey: String, artistKey: String) -> Bool {
        guard !titleKey.isEmpty, !artistKey.isEmpty else { return false }
        for dash in [" - ", " – ", " — ", "－", " -- "] {
            let parts = text.components(separatedBy: dash)
            guard parts.count == 2 else { continue }
            let a = ChineseScript.matchKey(parts[0]), b = ChineseScript.matchKey(parts[1])
            guard !a.isEmpty, !b.isEmpty else { continue }
            func isArtist(_ k: String) -> Bool { k.contains(artistKey) || artistKey.contains(k) }
            func isTitle(_ k: String) -> Bool { k.contains(titleKey) || titleKey.contains(k) }
            if (isArtist(a) && isTitle(b)) || (isTitle(a) && isArtist(b)) { return true }
        }
        return false
    }

    /// "Synthesizer：FRANTS": a short label, a full-width colon, then a name.
    static func isLabelLine(_ text: String) -> Bool {
        guard let colon = text.firstIndex(of: "\u{FF1A}") else { return false }
        let label = text[text.startIndex..<colon]
        return !label.isEmpty && label.count <= 30
    }

    static func isCredit(_ text: String) -> Bool {
        credit.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

/// Kugou's public lyric endpoints (unofficial, so every answer is checked and any surprise
/// means "nothing found"). Its lyrics carry the time of every word.
public struct KugouSource: FallbackLyricsSource {
    public struct Candidate: Equatable, Sendable {
        public var id: String
        public var accessKey: String
        public var title: String
        public var artist: String
        public var seconds: Double
        public var score: Int
    }

    public typealias Fetch = @Sendable (URLRequest) async throws -> Data

    public let name = "Kugou"
    public var givesWordTiming: Bool { true }
    private let fetch: Fetch

    public init(fetch: @escaping Fetch = KugouSource.liveFetch) {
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
            for keyword in Self.keywords(for: query) {
                let found = Self.parseSearch(try await fetch(Self.searchRequest(keyword, duration: query.duration)))
                for candidate in Self.pick(found, for: query).prefix(2) {
                    let data = try await fetch(Self.downloadRequest(id: candidate.id, accessKey: candidate.accessKey))
                    guard let lrc = Self.parseDownload(data, title: query.title, artist: query.artist) else { continue }
                    if candidate.seconds == 0 {
                        // Its own last line has to do for the length: inside the song, and past the middle of it.
                        guard let last = LRC.parse(lrc).last(where: { !$0.text.isEmpty })?.time, last < query.duration, last > query.duration * 0.55 else { continue }
                    }
                    return LRCLIBRecord(
                        id: LyricSourceName.kugouBase - (Int(candidate.id) ?? 0),
                        trackName: candidate.title,
                        artistName: candidate.artist,
                        albumName: nil,
                        // As with NetEase, the length the copy was timed against is not published.
                        duration: nil,
                        instrumental: false,
                        plainLyrics: nil,
                        syncedLyrics: lrc
                    )
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    /// What to search for: the artist and the title as they are, and when they are Chinese, as they are written in
    /// Simplified characters too. Kugou's search finds "周杰伦 - 告白气球" but nothing at all for "周杰倫 - 告白氣球",
    /// and a Traditional spelling is what Spotify and Apple Music give in Taiwan and Hong Kong.
    static func keywords(for query: TrackQuery) -> [String] {
        var out: [String] = []
        // Then the same without what is in brackets and with the first artist only: "Sam Fender & Olivia Dean" and
        // "(feat. …)" find nothing there.
        for q in [query, query.cleaned()] {
            let keyword = [q.artist, q.title].filter { !$0.isEmpty }.joined(separator: " - ")
            for one in [keyword, ChineseScript.convert(keyword, .toSimplified)] where !out.contains(one) { out.append(one) }
        }
        return out
    }

    // MARK: Requests

    static func searchRequest(_ keyword: String, duration: TimeInterval) -> URLRequest {
        var parts = URLComponents(string: "https://lyrics.kugou.com/search")!
        parts.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "man", value: "yes"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "duration", value: String(Int(duration * 1000))),
            URLQueryItem(name: "keyword", value: keyword),
        ]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return baseRequest(parts.url!)
    }

    static func downloadRequest(id: String, accessKey: String) -> URLRequest {
        var parts = URLComponents(string: "https://lyrics.kugou.com/download")!
        parts.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "accesskey", value: accessKey),
            URLQueryItem(name: "fmt", value: "krc"),
            URLQueryItem(name: "charset", value: "utf8"),
        ]
        return baseRequest(parts.url!)
    }

    private static func baseRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("LyricBar/1.0 (https://github.com/ethanyen-nthu/LyricBar)", forHTTPHeaderField: "User-Agent")
        return request
    }

    // MARK: Reading answers

    /// A number that may be written as text or as a number.
    private struct Flexible: Decodable {
        let text: String
        init(from decoder: Decoder) throws {
            let box = try decoder.singleValueContainer()
            if let value = try? box.decode(String.self) { text = value }
            else if let value = try? box.decode(Int.self) { text = String(value) }
            else { throw DecodingError.typeMismatch(String.self, .init(codingPath: decoder.codingPath, debugDescription: "not an id")) }
        }
    }

    private struct SearchAnswer: Decodable {
        struct Item: Decodable {
            let id: Flexible
            let accesskey: String
            let song: String?
            let singer: String?
            let duration: Int?
            let score: Int?
        }
        let candidates: [Item]?
    }

    public static func parseSearch(_ data: Data) -> [Candidate] {
        guard let answer = try? JSONDecoder().decode(SearchAnswer.self, from: data) else { return [] }
        return (answer.candidates ?? []).compactMap { item in
            // Some copies do not say how long the song is (0).
            guard let ms = item.duration, ms >= 0, let song = item.song, !song.isEmpty, !item.accesskey.isEmpty else { return nil }
            return Candidate(
                id: item.id.text, accessKey: item.accesskey, title: song,
                artist: item.singer ?? "", seconds: Double(ms) / 1000, score: item.score ?? 0
            )
        }
    }

    private struct DownloadAnswer: Decodable { let content: String? }

    /// The enhanced LRC in a download answer, or nil when it is not word-timed lyrics of a song.
    public static func parseDownload(_ data: Data, title: String = "", artist: String = "") -> String? {
        guard let answer = try? JSONDecoder().decode(DownloadAnswer.self, from: data),
              let content = answer.content, !content.isEmpty,
              let text = KRC.decode(base64: content)
        else { return nil }
        return KRC.enhancedLRC(from: text, title: title, artist: artist)
    }

    // MARK: Choosing

    /// Songs that are plainly the one playing: the same title (in either Chinese script,
    /// ignoring brackets), an artist in common and a length within a few seconds. Closest
    /// length first, then the better score. Wrong lyrics are worse than none.
    public static func pick(_ candidates: [Candidate], for q: TrackQuery) -> [Candidate] {
        let wantTitle = ChineseScript.matchKey(q.title)
        let wantArtist = ChineseScript.matchKey(q.artist)
        guard !wantTitle.isEmpty, q.duration > 0 else { return [] }
        let allowance = max(3, min(6, q.duration * 0.03))

        let wantQualifiers = qualifiers(in: q.title)
        return candidates
            .filter { candidate in
                guard ChineseScript.matchKey(candidate.title) == wantTitle else { return false }
                // "Night Song (EDM Remix)" is not "Night Song", though the key ignores brackets.
                guard qualifiers(in: candidate.title).isSubset(of: wantQualifiers) else { return false }
                guard candidate.seconds == 0 || abs(candidate.seconds - q.duration) <= allowance else { return false }
                if wantArtist.isEmpty { return true }
                let have = ChineseScript.matchKey(candidate.artist)
                return !have.isEmpty && (have.contains(wantArtist) || wantArtist.contains(have))
            }
            .sorted {
                // A copy of unknown length goes after every one whose length fits.
                let a = $0.seconds == 0 ? 100 : abs($0.seconds - q.duration), b = $1.seconds == 0 ? 100 : abs($1.seconds - q.duration)
                return abs(a - b) > 0.5 ? a < b : $0.score > $1.score
            }
    }
}

extension KugouSource {
    private static let versionWords = [
        "live", "remix", "mix", "edit", "acoustic", "instrumental", "karaoke", "cover", "demo", "piano", "dj",
        "现场", "現場", "伴奏", "纯音乐", "純音樂", "翻唱", "翻自",
    ]

    /// The version words in a title's brackets or after a dash ("(Live)", "- Radio Edit", "(EDM Remix)"):
    /// a copy of the song that is cut or played differently.
    static func qualifiers(in title: String) -> Set<String> {
        var parts: [String] = []
        let ns = title as NSString
        let brackets = try! NSRegularExpression(pattern: "[\\(\\[（【]([^\\)\\]）】]*)[\\)\\]）】]")
        for match in brackets.matches(in: title, range: NSRange(location: 0, length: ns.length)) {
            parts.append(ns.substring(with: match.range(at: 1)))
        }
        if let dash = title.range(of: " - ") { parts.append(String(title[dash.upperBound...])) }
        let text = parts.joined(separator: " ").lowercased()
        return Set(versionWords.filter { text.contains($0) })
    }
}

/// Where a lyric record came from, told by its number: LRCLIB's are positive, the other
/// sources use negative ones.
public enum LyricSourceName {
    /// Kugou records are numbered from here downwards, far from NetEase's.
    public static let kugouBase = -1_000_000_000_000
    /// Better Lyrics records are numbered from here downwards, below Kugou's.
    public static let betterLyricsBase = BetterLyricsSource.baseID

    public static func name(forRecordID id: Int) -> String {
        if id > 0 { return "LRCLIB #\(id)" }
        if id == DescriptionLyrics.recordID { return "the video's description" }
        if id == VocaDBSource.recordID { return "VocaDB" }
        if id == AutoLyrics.recordID { return "YouTube's automatic captions" }
        if id == LyricsFolder.recordID { return "your lyrics folder" }
        if id <= (AMLL.baseID + betterLyricsBase) / 2 { return "AMLL TTML DB" }
        if id <= betterLyricsBase / 2 { return "Better Lyrics" }
        return id <= kugouBase / 2 ? "Kugou" : "NetEase"
    }
}

/// Tries several other sources in turn.
public struct FallbackChain: FallbackLyricsSource {
    public let sources: [any FallbackLyricsSource]
    public var name: String { sources.map(\.name).joined(separator: " and ") }

    public init(_ sources: [any FallbackLyricsSource]) { self.sources = sources }

    public func find(_ query: TrackQuery) async -> LRCLIBRecord? {
        for source in sources {
            if let found = await source.find(query), found.hasSynced { return found }
        }
        return nil
    }
}

/// Lyrics that LRCLIB has timed by line, replaced by a copy that also has word timing, when
/// the two plainly agree.
public enum WordTimingUpgrade {
    /// True when at least half the lines carry word timing.
    public static func hasWords(_ record: LRCLIBRecord) -> Bool {
        let lines = LRC.parse(record.syncedLyrics ?? "").filter { !$0.text.isEmpty }
        guard !lines.isEmpty else { return false }
        return lines.filter { !$0.words.isEmpty }.count * 2 >= lines.count
    }

    /// `candidate` in place of `base` when it has word timing and the same lines at the same
    /// times: at least 70% of the base's lines are found in it within three seconds, and the
    /// typical gap is under a second. Two independent copies agreeing is the proof that the
    /// word-timed one is the same song, cut the same way. Otherwise nil.
    public static func upgraded(_ base: LRCLIBRecord, with candidate: LRCLIBRecord) -> LRCLIBRecord? {
        guard hasWords(candidate), let words = candidate.syncedLyrics else { return nil }
        let a = LRC.parse(base.syncedLyrics ?? "").map { (time: $0.time, key: ChineseScript.matchKey($0.text)) }.filter { !$0.key.isEmpty }
        let b = LRC.parse(words).map { (time: $0.time, key: ChineseScript.matchKey($0.text)) }.filter { !$0.key.isEmpty }
        guard a.count >= 4, b.count >= 4 else { return nil }

        // Two copies often split a long line differently, so one line being the start of (or inside)
        // the other counts, when it is long enough to mean something.
        func same(_ x: String, _ y: String) -> Bool {
            if x == y { return true }
            return min(x.count, y.count) >= 6 && (x.contains(y) || y.contains(x))
        }
        var gaps: [Double] = []
        for line in a {
            let near = b.filter { abs($0.time - line.time) <= 3 && same($0.key, line.key) }
            if let best = near.min(by: { abs($0.time - line.time) < abs($1.time - line.time) }) {
                gaps.append(best.time - line.time)
            }
        }
        guard Double(gaps.count) >= Double(a.count) * 0.7 else { return nil }
        let sorted = gaps.sorted()
        guard abs(sorted[sorted.count / 2]) <= 1.0 else { return nil }

        return LRCLIBRecord(
            id: candidate.id,
            trackName: base.trackName ?? candidate.trackName,
            artistName: base.artistName ?? candidate.artistName,
            albumName: base.albumName,
            duration: base.duration,
            instrumental: false,
            plainLyrics: base.plainLyrics,
            syncedLyrics: words
        )
    }
}
