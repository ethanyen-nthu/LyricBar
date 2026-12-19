// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// AMLL TTML DB: a public-domain (CC0) library of lyrics that people time by hand, word by word,
/// against the recording itself and that a team of reviewers checks to within about a tenth of a second.
/// It is a list of files on GitHub: one index of what exists, and one TTML file per song.
public enum AMLL {
    /// AMLL records are numbered from here downwards, between Better Lyrics' and Kugou's.
    public static let baseID = -6_000_000_000_000

    static let root = "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/"
    public static let indexURL = URL(string: root + "metadata/raw-lyrics-index.jsonl")!

    /// The address of a lyric file, or nil when the name in the index is not a plain file name.
    public static func fileURL(_ name: String) -> URL? {
        guard name.range(of: "^[A-Za-z0-9._-]{1,120}\\.ttml$", options: .regularExpression) != nil else { return nil }
        return URL(string: root + "raw-lyrics/" + name)
    }

    /// A number for a file that stays the same from one run to the next.
    static func recordID(for file: String) -> Int {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in file.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return baseID - Int(hash % 900_000_000)
    }
}

// MARK: - The index

public struct AMLLEntry: Equatable, Sendable {
    public var file: String
    public var titles: [String]
    public var artists: [String]
    public var spotifyIDs: [String]
    /// When the file was added, in milliseconds: the number its name starts with. A corrected
    /// copy of a song is a newer file.
    public var stamp: Int
}

public struct AMLLMatch: Equatable, Sendable {
    public var entry: AMLLEntry
    /// True when Spotify's own number for the track is in the file's list, so it is the recording
    /// that is playing and not just a song of the same name.
    public var byID: Bool
}

public struct AMLLIndex: Sendable {
    public private(set) var entries: [AMLLEntry]
    private var bySpotify: [String: [Int]] = [:]
    private var byTitle: [String: [Int]] = [:]

    public init(entries: [AMLLEntry]) {
        self.entries = entries
        for (position, entry) in entries.enumerated() {
            for id in entry.spotifyIDs where !id.isEmpty { bySpotify[id, default: []].append(position) }
            var keys = Set<String>()
            for title in entry.titles {
                let key = ChineseScript.matchKey(title)
                if !key.isEmpty { keys.insert(key) }
            }
            for key in keys { byTitle[key, default: []].append(position) }
        }
    }

    /// One line of the index file is one song: `{"metadata":[["musicName",["…"]],…],"rawLyricFile":"….ttml"}`.
    /// Lines that are not that are skipped.
    public static func parse(_ data: Data) -> AMLLIndex {
        var entries: [AMLLEntry] = []
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let file = object["rawLyricFile"] as? String,
                  let rows = object["metadata"] as? [[Any]] else { continue }
            var values: [String: [String]] = [:]
            for row in rows where row.count == 2 {
                if let key = row[0] as? String, let list = row[1] as? [String] { values[key] = list }
            }
            guard let titles = values["musicName"], !titles.isEmpty else { continue }
            let stamp = Int(file.prefix(while: { $0.isNumber })) ?? 0
            entries.append(AMLLEntry(
                file: file, titles: titles, artists: values["artists"] ?? [],
                spotifyIDs: values["spotifyId"] ?? [], stamp: stamp
            ))
        }
        return AMLLIndex(entries: entries)
    }

    /// The songs that could be this one, best first: those with Spotify's number for the track, then
    /// those with the same title and the same artist and no different version in the title ("Live",
    /// "Remix"…). Newer files come before older ones. At most three.
    public func matches(for query: TrackQuery) -> [AMLLMatch] {
        var found: [AMLLMatch] = []
        var seen = Set<String>()
        func add(_ position: Int, byID: Bool) {
            let entry = entries[position]
            if seen.insert(entry.file).inserted { found.append(AMLLMatch(entry: entry, byID: byID)) }
        }
        if !query.spotifyID.isEmpty, let positions = bySpotify[query.spotifyID] {
            for position in positions.sorted(by: { entries[$0].stamp > entries[$1].stamp }) { add(position, byID: true) }
        }
        let titleKey = ChineseScript.matchKey(query.title)
        let artistKeys = Self.artistKeys(query.artist)
        // A name is not enough for a recording that has been sped up, slowed, or made into something else.
        if !titleKey.isEmpty, !artistKeys.isEmpty, !Self.isAltered(query.title), let positions = byTitle[titleKey] {
            let wanted = KugouSource.qualifiers(in: query.title)
            for position in positions.sorted(by: { entries[$0].stamp > entries[$1].stamp }) {
                let entry = entries[position]
                guard entry.titles.contains(where: { ChineseScript.matchKey($0) == titleKey && KugouSource.qualifiers(in: $0) == wanted })
                else { continue }
                let have = entry.artists.flatMap(Self.artistKeys)
                guard artistKeys.contains(where: { want in have.contains(where: { Self.sameArtist($0, want) }) }) else { continue }
                add(position, byID: false)
            }
        }
        return Array(found.prefix(3))
    }

    private static let alteredWords = try! NSRegularExpression(
        pattern: #"\b(nightcore|karaoke|mashup|8d audio|8d|bass boosted|slowed|sped up|speed up|sped-up|reverb)\b"#, options: .caseInsensitive)

    /// True when the title says the recording is a sped-up, slowed, nightcore, karaoke or mashup version
    /// of the song: the hand-timed lyrics are for the original.
    static func isAltered(_ title: String) -> Bool {
        if SpeedVariant.claim(in: title) != nil { return true }
        return alteredWords.firstMatch(in: title, range: NSRange(location: 0, length: (title as NSString).length)) != nil
    }

    /// "Hebe Tien, A-Mei" is two artists; an entry's artist can be written the same way.
    static func artistKeys(_ artist: String) -> [String] {
        var parts = [artist]
        for separator in [",", "，", "、", " & ", "&", "/", ";", "；", " feat. ", " ft. ", " x ", " × "] {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        return parts.map(ChineseScript.matchKey).filter { !$0.isEmpty }
    }

    /// The same name, or one inside the other when it is long enough to mean something ("jaychou" in
    /// "jaychou周杰伦"); never a single letter inside a name.
    static func sameArtist(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        return short.count >= 2 && long.contains(short)
    }
}

// MARK: - TTML

/// What a lyric file says: enhanced LRC text (`[mm:ss.xx]<mm:ss.xx>word<mm:ss.xx>word`) the rest of
/// the app already understands, how many lines there are, and when the last one ends.
public struct TTMLLyrics: Equatable, Sendable {
    public var lrc: String
    public var lineCount: Int
    public var lastEnd: Double
}

public enum AMLLFile {
    /// Reads a TTML lyric file. Words that are not sung by the main voice (backing vocals, translations,
    /// romanisation) are left out, so the lines are the ones a plain lyric copy would have. Nil when
    /// fewer than three lines come out.
    public static func parse(_ data: Data) -> TTMLLyrics? {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = reader
        guard parser.parse() || !reader.lines.isEmpty else { return nil }
        return reader.result()
    }

    /// "01:02.345", "1:02:03.5", "62.345" or "62.345s", in seconds.
    static func seconds(_ text: String) -> Double? {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.hasSuffix("s") { t.removeLast() }
        let parts = t.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part), value >= 0, value.isFinite else { return nil }
            total = total * 60 + value
        }
        return total
    }

    static func stamp(_ seconds: Double) -> String {
        let hundredths = max(0, Int((seconds * 100).rounded()))
        return String(format: "%02d:%02d.%02d", hundredths / 6000, (hundredths % 6000) / 100, hundredths % 100)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        struct Word { var time: Double; var text: String }
        struct Line { var begin: Double?; var end: Double?; var words: [Word] = []; var loose = "" }
        enum Kind { case skipped, word, inside, plain }

        var lines: [Line] = []
        var bodyEnd: Double?
        private var line: Line?
        private var word: Word?
        private var stack: [Kind] = []

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            switch name {
            case "body":
                bodyEnd = attributes["dur"].flatMap(AMLLFile.seconds)
            case "p":
                line = Line(begin: attributes["begin"].flatMap(AMLLFile.seconds), end: attributes["end"].flatMap(AMLLFile.seconds))
            case "span":
                guard line != nil else { stack.append(.plain); return }
                if stack.contains(.skipped) || attributes["ttm:role"] != nil {
                    stack.append(.skipped)
                } else if word != nil {
                    stack.append(.inside)
                } else if let time = attributes["begin"].flatMap(AMLLFile.seconds) {
                    word = Word(time: time, text: "")
                    stack.append(.word)
                } else {
                    stack.append(.plain)
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard line != nil, !stack.contains(.skipped) else { return }
            if word != nil {
                word!.text += string
            } else if string.allSatisfy(\.isWhitespace) {
                // A space between two words belongs to the word before it.
                if let last = line!.words.indices.last, !line!.words[last].text.hasSuffix(" ") { line!.words[last].text += " " }
            } else {
                line!.loose += string
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "span":
                guard let kind = stack.popLast(), kind == .word, let finished = word else { return }
                word = nil
                if finished.text.allSatisfy(\.isWhitespace) {
                    if let last = line?.words.indices.last, !finished.text.isEmpty { line!.words[last].text += " " }
                } else {
                    line?.words.append(finished)
                }
            case "p":
                if let finished = line { lines.append(finished) }
                line = nil
                word = nil
                stack.removeAll()
            default:
                break
            }
        }

        func result() -> TTMLLyrics? {
            var rows: [(time: Double, text: String)] = []
            var lastEnd = bodyEnd ?? 0
            var previous = 0.0
            for line in lines.sorted(by: { ($0.begin ?? $0.words.first?.time ?? 0) < ($1.begin ?? $1.words.first?.time ?? 0) }) {
                var words = line.words
                if !words.isEmpty {
                    words[0].text = String(words[0].text.drop(while: { $0.isWhitespace }))
                    while let tail = words[words.count - 1].text.last, tail.isWhitespace { words[words.count - 1].text.removeLast() }
                }
                words = words.filter { !$0.text.isEmpty }
                let start: Double
                var text = ""
                if words.count >= 2 {
                    var time = max(words[0].time, previous)
                    start = time
                    for word in words {
                        time = max(time, word.time)
                        text += "<\(AMLLFile.stamp(time))>" + word.text
                    }
                    lastEnd = max(lastEnd, line.end ?? 0, time)
                } else {
                    let plain = words.first?.text ?? line.loose.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !plain.isEmpty, let begin = line.begin ?? words.first?.time else { continue }
                    start = max(begin, previous)
                    text = plain
                    lastEnd = max(lastEnd, line.end ?? begin)
                }
                previous = start
                rows.append((start, text))
            }
            guard rows.count >= 3 else { return nil }
            let lrc = rows.map { "[\(AMLLFile.stamp($0.time))]\($0.text)" }.joined(separator: "\n")
            return TTMLLyrics(lrc: lrc, lineCount: rows.count, lastEnd: lastEnd)
        }
    }
}

// MARK: - Keeping the index

/// The index is a 2 MB file that changes a few times a day. It is fetched once, kept on disk for
/// a day, and searched in memory; a lookup never waits for it for long.
public actor AMLLIndexStore {
    public static let shared = AMLLIndexStore(cacheFile: AMLLIndexStore.defaultCacheFile)

    public static var defaultCacheFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LyricBar", isDirectory: true)
            .appendingPathComponent("amll-index.jsonl")
    }

    private let cacheFile: URL?
    private let maxAge: TimeInterval
    private var current: AMLLIndex?
    private var loadedAt: Date?
    private var loading: Task<AMLLIndex?, Never>?

    public init(cacheFile: URL? = nil, maxAge: TimeInterval = 24 * 3600) {
        self.cacheFile = cacheFile
        self.maxAge = maxAge
    }

    /// Starts reading the index now, so the first song does not wait for it.
    public func warmUp(fetch: @escaping AMLLSource.Fetch = AMLLSource.liveFetch) {
        if current != nil, let loadedAt, Date().timeIntervalSince(loadedAt) < maxAge { return }
        _ = startLoading(fetch: fetch)
    }

    /// The index, waiting up to `seconds` for a first copy. An old copy is used straight away while
    /// a new one is fetched.
    public func index(fetch: @escaping AMLLSource.Fetch, waitingUpTo seconds: Double) async -> AMLLIndex? {
        if let current, let loadedAt, Date().timeIntervalSince(loadedAt) < maxAge { return current }
        let task = startLoading(fetch: fetch)
        if let current { return current }
        return await withTaskGroup(of: AMLLIndex?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func startLoading(fetch: @escaping AMLLSource.Fetch) -> Task<AMLLIndex?, Never> {
        if let loading { return loading }
        let cacheFile = cacheFile, maxAge = maxAge
        let task = Task<AMLLIndex?, Never> { [weak self] in
            let loaded = await Self.load(fetch: fetch, cacheFile: cacheFile, maxAge: maxAge)
            await self?.finished(loaded)
            return loaded
        }
        loading = task
        return task
    }

    private func finished(_ loaded: AMLLIndex?) {
        if let loaded { current = loaded; loadedAt = Date() }
        loading = nil
    }

    private static func load(fetch: AMLLSource.Fetch, cacheFile: URL?, maxAge: TimeInterval) async -> AMLLIndex? {
        var stale: AMLLIndex?
        if let cacheFile, let data = try? Data(contentsOf: cacheFile) {
            let parsed = AMLLIndex.parse(data)
            if parsed.entries.count >= 100 {
                let attributes = try? FileManager.default.attributesOfItem(atPath: cacheFile.path)
                if let modified = attributes?[.modificationDate] as? Date, Date().timeIntervalSince(modified) < maxAge { return parsed }
                stale = parsed
            }
        }
        var request = URLRequest(url: AMLL.indexURL)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("LyricBar/1.0 (https://github.com/ethanyen-nthu/LyricBar)", forHTTPHeaderField: "User-Agent")
        guard let data = try? await fetch(request) else { return stale }
        let parsed = AMLLIndex.parse(data)
        // A page that is not the index (an error page, an empty file) must not replace a good copy.
        guard parsed.entries.count >= 100 else { return stale }
        if let cacheFile {
            try? FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cacheFile, options: .atomic)
        }
        return parsed
    }
}

// MARK: - The source

public struct AMLLSource: FallbackLyricsSource {
    public typealias Fetch = @Sendable (URLRequest) async throws -> Data

    public let name = "AMLL TTML DB"
    public var givesWordTiming: Bool { true }
    private let fetch: Fetch
    private let store: AMLLIndexStore

    public init(fetch: @escaping Fetch = AMLLSource.liveFetch, store: AMLLIndexStore = .shared) {
        self.fetch = fetch
        self.store = store
    }

    public static let liveFetch: Fetch = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count < 30_000_000 else {
            throw LyricsError.invalidResponse
        }
        return data
    }

    public func find(_ query: TrackQuery) async -> LRCLIBRecord? {
        guard !query.title.isEmpty, let index = await store.index(fetch: fetch, waitingUpTo: 4) else { return nil }
        var seen = Set<String>()
        var tried = 0
        for variant in Self.variants(of: query) {
            for match in index.matches(for: variant) where seen.insert(match.entry.file).inserted {
                tried += 1
                guard tried <= 3 else { return nil }
                guard let url = AMLL.fileURL(match.entry.file) else { continue }
                var request = URLRequest(url: url)
                request.timeoutInterval = 8
                request.setValue("LyricBar/1.0 (https://github.com/ethanyen-nthu/LyricBar)", forHTTPHeaderField: "User-Agent")
                guard let data = try? await fetch(request), data.count < 2_000_000, let lyrics = AMLLFile.parse(data) else { continue }
                if !match.byID, !Self.fits(lastEnd: lyrics.lastEnd, duration: query.duration) { continue }
                return LRCLIBRecord(
                    id: AMLL.recordID(for: match.entry.file),
                    trackName: match.entry.titles.first ?? query.title,
                    artistName: match.entry.artists.first ?? query.artist,
                    albumName: nil,
                    // What the lyrics were timed against is the recording, whose length the file does not give.
                    duration: nil,
                    instrumental: false,
                    plainLyrics: nil,
                    syncedLyrics: lyrics.lrc
                )
            }
        }
        return nil
    }

    /// The song as it was asked for, then cleaned of "(feat. X)" and "- Remastered", then by its Chinese,
    /// Japanese or Korean words alone.
    static func variants(of query: TrackQuery) -> [TrackQuery] {
        var list = [query, query.cleaned()]
        if let head = query.cjkHead() { list.append(head) }
        var seen = Set<TrackQuery>()
        return list.filter { seen.insert($0).inserted }
    }

    /// A song whose Spotify number is not known is accepted when its last line ends inside the song: not
    /// after the end, and not so early that it is plainly another version (a short edit, a live medley).
    static func fits(lastEnd: Double, duration: TimeInterval) -> Bool {
        guard duration > 0 else { return true }
        return lastEnd <= duration + 2.5 && lastEnd >= duration - 45
    }
}
