// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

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

    public init(
        id: Int,
        trackName: String? = nil,
        artistName: String? = nil,
        albumName: String? = nil,
        duration: Double? = nil,
        instrumental: Bool? = nil,
        plainLyrics: String? = nil,
        syncedLyrics: String? = nil
    ) {
        self.id = id
        self.trackName = trackName
        self.artistName = artistName
        self.albumName = albumName
        self.duration = duration
        self.instrumental = instrumental
        self.plainLyrics = plainLyrics
        self.syncedLyrics = syncedLyrics
    }

    public var hasSynced: Bool { !(syncedLyrics ?? "").isEmpty }

    /// The time of the last timed line, if the copy has any.
    public var lastLineTime: TimeInterval? {
        guard let text = syncedLyrics, !text.isEmpty else { return nil }
        return LRC.parse(text).map(\.time).max()
    }

    /// How many seconds the last timed line is past the length the copy itself lists; 0 when it is not, or when
    /// the copy lists no length or has no timed lines.
    public var overrun: TimeInterval {
        guard let duration, duration > 0, let last = lastLineTime else { return 0 }
        return max(0, last - duration)
    }

    /// The last timed line is well past `length`: more than a closing credit's few seconds after the last note.
    public func runsPast(_ length: TimeInterval) -> Bool {
        guard length > 0, let last = lastLineTime else { return false }
        return last - length > max(8, length * 0.04)
    }

    /// A copy whose lines run well past the length it lists itself was timed against some other recording, or
    /// is wrong, and every line of it is out. (LRCLIB holds dozens of uploads of one long version's lyrics filed
    /// under the lengths of shorter cuts, and they agree with each other, so being in the majority proves nothing.)
    public var runsPastItsLength: Bool {
        guard let duration, duration > 0 else { return false }
        return runsPast(duration)
    }

    public var hasContent: Bool {
        instrumental == true || hasSynced || !(plainLyrics ?? "").isEmpty
    }

    public var hasPlainText: Bool { !(plainLyrics ?? "").isEmpty }

    /// How good a record is to show, lower being better: timed lyrics, then plain
    /// text, then nothing but an "instrumental" flag (which LRCLIB sometimes sets on
    /// songs that do have words).
    var lyricsRank: Double {
        if hasSynced { return 0 }
        return hasPlainText ? 10 : 12
    }
}

public enum LyricsError: Error, LocalizedError {
    case http(Int)
    case invalidResponse
    case lookupFailed(String)

    public var errorDescription: String? {
        switch self {
        case .http(let code): return "Lyrics server returned HTTP \(code)"
        case .invalidResponse: return "Unexpected response from lyrics server"
        case .lookupFailed(let reason): return reason
        }
    }
}

/// What we know about the song that is playing.
public struct TrackQuery: Sendable, Hashable {
    public var title: String
    public var artist: String
    public var album: String
    public var duration: TimeInterval
    /// Spotify's own number for the track ("0F02KChKwbcQ3tk4q1YxLH"), when the song is playing in Spotify.
    /// Empty otherwise.
    public var spotifyID: String

    public init(title: String, artist: String, album: String, duration: TimeInterval, spotifyID: String = "") {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.spotifyID = spotifyID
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

        return TrackQuery(title: t, artist: a, album: album, duration: duration, spotifyID: spotifyID)
    }

    /// "七里香 Qi-Li-Xiang" by "周杰倫 Jay Chou" is 七里香 by 周杰倫 in the lyrics database: the
    /// Chinese, Japanese or Korean words alone, when the rest is plain Latin words (a translation
    /// or a romanisation). Nil when neither the title nor the artist is written that way.
    public func cjkHead() -> TrackQuery? {
        let t = Self.cjkWords(title), a = Self.cjkWords(artist)
        guard t != nil || a != nil else { return nil }
        return TrackQuery(title: t ?? title, artist: a ?? artist, album: album, duration: duration, spotifyID: spotifyID)
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF, 0x1100...0x11FF, 0xAC00...0xD7AF: return true
        default: return ChineseScript.containsHan(String(scalar))
        }
    }

    /// "楓Maple Leaf" as "楓 Maple Leaf": a name and its translation written without a space between them. Only when
    /// one half is wholly in the one script and the rest in Latin letters; "我的OK繃" stays as it is.
    static func spacedScripts(_ text: String) -> String {
        let marks = Array(text.unicodeScalars)
        let han = marks.map(isCJK)
        guard let first = han.first, let last = han.last, first != last else { return text }
        let turns = (1..<marks.count).filter { han[$0] != han[$0 - 1] }
        // One change of script in the whole text (spaces and Latin signs count as Latin).
        guard turns.count == 1, let turn = turns.first else { return text }
        let latin = first ? marks[turn...] : marks[..<turn]
        guard latin.allSatisfy(\.isASCII), latin.filter({ CharacterSet.letters.contains($0) }).count >= 3,
              !latin.contains(where: { "()[]{}".unicodeScalars.contains($0) }) else { return text }
        let half = { (part: ArraySlice<Unicode.Scalar>) -> String in
            var out = String.UnicodeScalarView()
            out.append(contentsOf: part)
            return String(out).trimmingCharacters(in: .whitespaces)
        }
        return half(marks[..<turn]) + " " + half(marks[turn...])
    }

    static func cjkWords(_ text: String) -> String? {
        let words = spacedScripts(text).split(separator: " ").map(String.init)
        guard words.count >= 2 else { return nil }
        let kept = words.filter { $0.unicodeScalars.contains(where: isCJK) }
        let dropped = words.filter { !$0.unicodeScalars.contains(where: isCJK) }
        guard !kept.isEmpty, !dropped.isEmpty else { return nil }
        guard dropped.allSatisfy({ $0.unicodeScalars.allSatisfy { $0.isASCII } }) else { return nil }
        // What is kept is Chinese, Japanese or Korean only: no Latin letters mixed into a word, no brackets.
        for word in kept {
            if word.unicodeScalars.contains(where: { $0.isASCII && CharacterSet.letters.contains($0) }) { return nil }
            if word.contains(where: { "([{（【《「『".contains($0) }) { return nil }
        }
        return kept.joined(separator: " ")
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
                duration: duration,
                spotifyID: spotifyID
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
        t = plainLatin(convert(t, .toSimplified).lowercased())
        return String(t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// "L'éternel" as "l'eternel": some write accents and some do not. Only in Latin letters; in Japanese they make another letter.
    static func plainLatin(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0x00C0...0x024F).contains($0.value) || (0x1E00...0x1EFF).contains($0.value) || (0x0300...0x036F).contains($0.value) }) else { return text }
        var out = ""
        for character in text {
            let value = character.unicodeScalars.first?.value ?? 0
            out += value < 0x0250 || (0x1E00...0x1EFF).contains(value) ? String(character).folding(options: .diacriticInsensitive, locale: nil) : String(character)
        }
        return out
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
        // LyricBar keeps its own cache of what it found. A "not found" that URLSession
        // remembered must never hide lyrics that were added later, or that a reload asks for.
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        try await LRCLIBPace.shared.turn()
        var (data, response) = try await URLSession.shared.data(for: req)
        // Asked too often: everything waits, as the server says, and then this is asked again, a little later each time.
        for attempt in 1...3 {
            guard let busy = response as? HTTPURLResponse, busy.statusCode == 429 else { break }
            let said = busy.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 1.5 * Double(attempt)
            await LRCLIBPace.shared.hold(min(max(said, 0.5), 8))
            try await LRCLIBPace.shared.turn()
            (data, response) = try await URLSession.shared.data(for: req)
        }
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
        // "Too many requests" and "timed out" say nothing about the song, so they are not "not found".
        if status != 429, status != 408, (400...499).contains(status) { return nil }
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
        if status != 429, status != 408, (400...499).contains(status) { return [] }
        throw LyricsError.http(status)
    }
}

/// Keeps LyricBar from asking LRCLIB, which is free and run by volunteers, faster than it likes to be asked.
actor LRCLIBPace {
    static let shared = LRCLIBPace()
    private let gap: TimeInterval
    /// When the next request may go out.
    private var next = Date.distantPast

    init(gap: TimeInterval = 0.12) { self.gap = gap }

    /// Waits until it is this request's turn.
    func turn() async throws {
        let now = Date()
        let mine = max(now, next)
        next = mine.addingTimeInterval(gap)
        let wait = mine.timeIntervalSince(now)
        if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
    }

    /// Nobody asks anything for this long.
    func hold(_ seconds: TimeInterval) { next = max(next, Date().addingTimeInterval(seconds)) }
}

/// Where lyric records come from. LRCLIB is the real one; tests use a stand-in.
public protocol LyricsSource: Sendable {
    func get(_ q: TrackQuery) async throws -> LRCLIBRecord?
    func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord]
}

extension LRCLIBClient: LyricsSource {}

/// What a lookup found, and what it tried on the way, so a miss can be explained.
public struct LookupResult: Sendable {
    public var record: LRCLIBRecord?
    /// Set only when nothing was found and a request failed, which means "not found"
    /// can't be trusted and the lookup is worth repeating.
    public var failure: String?
    public var trace: [String]
    /// Every copy of the song the searches turned up, for offering the other versions.
    public var candidates: [LRCLIBRecord] = []
    /// True when the copy was taken for the song by its name and artist alone, with no copy anywhere near
    /// the length of the video: its timing is the studio recording's, not the video's.
    public var studioOnly: Bool = false
    /// Set when the title says the song was sped up or slowed and no copy is timed to it: the record's times were
    /// multiplied by `factor` from the studio recording's, which is `studioLength` seconds long.
    public var speed: SpeedChange?
    /// When a word-timed source's lines replaced the copy that was found, the copy they replaced: the studio
    /// recording's timing is judged from it, because the copies of the song that others published are timed
    /// like it (with the same credits and the same split of long lines), and the rebuilt copy is not.
    public var timingBase: LRCLIBRecord?
}

public struct SpeedChange: Equatable, Sendable {
    public var factor: Double
    public var studioLength: Double

    public init(factor: Double, studioLength: Double) {
        self.factor = factor
        self.studioLength = studioLength
    }
}

private struct TooManyFailures: Error {}

public struct LyricsProvider: Sendable {
    public let client: any LyricsSource

    public init(client: any LyricsSource = LRCLIBClient()) {
        self.client = client
    }

    /// Finds the best record for a track, or throws when nothing was found and the
    /// lyrics server could not be reached properly.
    public func fetch(_ query: TrackQuery) async throws -> LRCLIBRecord? {
        let result = try await lookup(query)
        if let record = result.record { return record }
        if let failure = result.failure { throw LyricsError.lookupFailed(failure) }
        return nil
    }

    /// In order: an exact lookup and a search for the track as Spotify names it, then
    /// with a cleaned-up title and artist, then in the other Chinese script; finally
    /// searches that ignore the artist, which only accept a result that is plainly the
    /// same recording.
    ///
    /// Timed lyrics always win. A record with only plain text (or a bare "instrumental"
    /// flag) is kept as a fallback while the search goes on, because LRCLIB often holds
    /// several copies of one song and the exact lookup can land on the untimed one.
    /// A single failed request doesn't end the lookup; two do.
    ///
    /// `words` (and `moreWords`), sources whose lyrics carry word timing, are asked in turn about a
    /// song LRCLIB has timed by line only; the first copy that plainly agrees with LRCLIB's is used instead.
    /// For a video (`isVideo`) a word-timed copy of the studio recording is also moved onto the video.
    ///
    /// `anyLength`: when the song is only known in a recording of quite another length, its words are taken with that
    /// one's times. Only for somebody who can hear where the lines are.
    ///
    /// `first` is asked before LRCLIB and wins whenever it has timed lyrics: it is for a source whose lyrics were
    /// timed by hand against this very recording (AMLL TTML DB), which is more than a copy that merely agrees with
    /// what LRCLIB has can say.
    public func lookup(
        _ query: TrackQuery,
        first: (any FallbackLyricsSource)? = nil,
        extra: (any FallbackLyricsSource)? = nil,
        words: (any FallbackLyricsSource)? = nil,
        moreWords: [any FallbackLyricsSource] = [],
        names: (any SongNameSource)? = nil,
        isVideo: Bool = false,
        anyLength: Bool = false,
        early: (@Sendable (LRCLIBRecord) async -> Void)? = nil
    ) async throws -> LookupResult {
        var result: LookupResult
        // The hand-timed source is asked at the same time as the database, not before it, so a slow answer from one
        // does not hold up the other.
        let hand = first.map { first in Task { await first.find(query) } }
        defer { hand?.cancel() }
        result = try await withTaskCancellationHandler {
            try await lookupRecord(query, hand: hand, handName: first?.name ?? "", extra: extra, words: words, moreWords: moreWords,
                                   names: names, isVideo: isVideo, anyLength: anyLength, early: SongVersion.isInstrumental(query.title) ? nil : early)
        } onCancel: { hand?.cancel() }
        // An instrumental recording is as long as the song, and the lookup drops "(Instrumental)" when it cleans the
        // title, so the song's sung lyrics would fit it. They are not its lyrics.
        if SongVersion.isInstrumental(query.title), result.failure == nil { SongVersion.settle(&result, for: query) }
        return result
    }

    private func lookupRecord(
        _ query: TrackQuery,
        hand: Task<LRCLIBRecord?, Never>?,
        handName: String,
        extra: (any FallbackLyricsSource)?,
        words: (any FallbackLyricsSource)?,
        moreWords: [any FallbackLyricsSource],
        names: (any SongNameSource)?,
        isVideo: Bool,
        anyLength: Bool,
        early: (@Sendable (LRCLIBRecord) async -> Void)?
    ) async throws -> LookupResult {
        let started = Date()
        var run = LookupRun(source: client)
        var primary: LRCLIBRecord?
        do {
            primary = try await run.find(query)
        } catch is TooManyFailures {
            // Fall through with whatever was found so far.
        }
        // Lines that fit are worth showing now; the time of every word can follow.
        if let early, let primary, primary.hasSynced, Self.lengthFits(primary, query) { await early(primary) }
        if let found = await hand?.value, found.hasSynced {
            return LookupResult(record: found, failure: nil, trace: ["\(handName): timed by hand against this recording, used before the other sources"])
        }
        run.trace.append(String(format: "  %.1f s so far", Date().timeIntervalSince(started)))
        if var primary {
            var timingBase: LRCLIBRecord?
            if primary.hasSynced, !WordTimingUpgrade.hasWords(primary) {
                let timed = await wordTimedCopy(for: primary, query: query, seen: run.seen, sources: [words].compactMap { $0 } + moreWords, names: names, isVideo: isVideo)
                run.trace += timed.trace
                if let better = timed.record {
                    timingBase = primary
                    primary = better
                }
            }
            var found = LookupResult(record: primary, failure: nil, trace: run.trace, candidates: run.seen)
            found.timingBase = timingBase
            return found
        }
        // LRCLIB had nothing timed. Another source, if the person turned one on, gets a go
        // before settling for plain text or for "not found".
        if let extra {
            if let found = await extra.find(query), found.hasSynced {
                run.trace.append("\(extra.name): found timed lyrics")
                return LookupResult(record: found, failure: nil, trace: run.trace, candidates: run.seen)
            }
            run.trace.append("\(extra.name): nothing for this song")
        }
        // Nothing under this name: ask again under the ones the song has elsewhere.
        if run.fallback?.hasPlainText != true, let names {
            for other in await names.names(for: query, isVideo: isVideo) {
                run.trace.append("also known as \"\(other.title)\" by \"\(other.artist)\":")
                if let found = try? await run.find(other), found.hasSynced {
                    let timed = await wordTimedCopy(for: found, query: other, seen: run.seen, sources: [words].compactMap { $0 } + moreWords, names: nil, isVideo: isVideo)
                    run.trace += timed.trace
                    var result = LookupResult(record: timed.record ?? found, failure: nil, trace: run.trace, candidates: run.seen)
                    if timed.record != nil { result.timingBase = found }
                    return result
                }
                if let extra, let found = await extra.find(other), found.hasSynced {
                    run.trace.append("\(extra.name): found timed lyrics")
                    return LookupResult(record: found, failure: nil, trace: run.trace, candidates: run.seen)
                }
            }
        }
        // A sped-up or slowed version: no copy is timed to it, but the studio recording's is, and the speed is the
        // difference in length.
        if let sped = await speedVariant(for: query, seen: run.seen) {
            run.trace.append(sped.note)
            return LookupResult(record: sped.record, failure: nil, trace: run.trace, candidates: run.seen,
                                studioOnly: true, speed: SpeedChange(factor: sped.factor, studioLength: sped.studioLength))
        }
        // Only another recording of the song is known (a remix, a live or a longer version): its words are right, its times a guess.
        if anyLength, run.fallback == nil, !isVideo, let other = StudioTiming.otherRecording(among: run.seen, for: query) {
            run.trace.append("  only a recording of another length is known: using \(LookupRun.describe(other)), its times as a guess")
            return LookupResult(record: other, failure: nil, trace: run.trace, candidates: run.seen, studioOnly: true)
        }
        return LookupResult(
            record: run.fallback,
            failure: run.fallback == nil ? run.firstFailure : nil,
            trace: run.trace,
            candidates: run.seen
        )
    }

    /// True when the record's length is within about three quarters of a second of the song
    /// playing, or when either length is unknown (nothing to compare).
    public static func lengthFits(_ record: LRCLIBRecord, _ q: TrackQuery) -> Bool {
        guard let duration = record.duration, q.duration > 0 else { return true }
        return abs(duration - q.duration) <= 0.75
    }

    /// `candidate` is at least half a second closer in length to the song than `other`.
    public static func isClearlyCloser(_ candidate: LRCLIBRecord, than other: LRCLIBRecord, to q: TrackQuery) -> Bool {
        guard q.duration > 0, let a = candidate.duration, let b = other.duration else { return false }
        return abs(a - q.duration) + 0.5 < abs(b - q.duration)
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
            if !sameArtist, plainlySomeoneElse(record.artistName ?? "", q.artist), q.title.split(separator: " ").count < 4 { continue }
            let score = diff + record.lyricsRank + (sameArtist ? 0 : 2)
            if best == nil || score < best!.score { best = (record, score) }
        }
        return best?.record
    }

    /// Two artists both written in Latin letters with no word in common. An artist can be spelled in another script
    /// ("Eric Chou" and 周興哲), but these two are different people, and a short title such as "Broken Halo" is the
    /// name of many songs. (A long one is most likely a cover, which is sung to the same words.)
    static func plainlySomeoneElse(_ a: String, _ b: String) -> Bool {
        func words(_ name: String) -> Set<String>? {
            let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
            let letters = plain.unicodeScalars.filter { $0.properties.isAlphabetic }
            guard letters.count >= 3, letters.allSatisfy({ $0.isASCII }) else { return nil }
            return Set(plain.split { !$0.isLetter && !$0.isNumber }.map(String.init)).subtracting(["the", "and", "feat", "ft", "with", "dj", "mc"])
        }
        guard let one = words(a), let other = words(b), !one.isEmpty, !other.isEmpty else { return false }
        return one.isDisjoint(with: other)
    }

    /// The same song by the same artist whose length is a few seconds off. Services cut
    /// silence differently, so Spotify can call a song 248 s while the lyrics were timed
    /// against a 253 s copy. Timed lyrics only, closest length wins, and the allowance
    /// stays small (4 % of the song, at most 10 s) so an extended or live version, which
    /// would drift, is still turned away.
    static func pickLoose(_ records: [LRCLIBRecord], for q: TrackQuery) -> LRCLIBRecord? {
        guard q.duration > 0 else { return nil }
        let wantTitle = ChineseScript.matchKey(q.title)
        let wantArtist = ChineseScript.matchKey(q.artist)
        guard !wantTitle.isEmpty, !wantArtist.isEmpty else { return nil }
        let allowance = max(4, min(10, q.duration * 0.04))

        var best: (record: LRCLIBRecord, diff: Double)?
        for record in records where record.hasSynced {
            guard let duration = record.duration else { continue }
            guard ChineseScript.matchKey(record.trackName ?? "") == wantTitle else { continue }
            let haveArtist = ChineseScript.matchKey(record.artistName ?? "")
            guard !haveArtist.isEmpty, haveArtist.contains(wantArtist) || wantArtist.contains(haveArtist) else { continue }
            let diff = abs(duration - q.duration)
            guard diff <= allowance else { continue }
            if best == nil || diff < best!.diff { best = (record, diff) }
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
            // A copy that lists no length is judged by the song: lines running well past its end are not its lyrics.
            if record.duration == nil, record.runsPast(q.duration) { continue }
            scored.append(Scored(record: record, score: diff + record.lyricsRank))
        }
        return scored.min(by: { $0.score < $1.score })?.record
    }
}

/// One lookup in progress: the requests made so far, what went wrong, and the best
/// untimed record seen.
private struct LookupRun {
    let source: any LyricsSource
    var trace: [String] = []
    var failures = 0
    var firstFailure: String?
    var fallback: LRCLIBRecord?
    /// Every search result so far, for the final look at near matches.
    var seen: [LRCLIBRecord] = []

    mutating func find(_ query: TrackQuery) async throws -> LRCLIBRecord? {
        let cleaned = query.cleaned()
        var wanted: [TrackQuery] = [query, cleaned]
        wanted += cleaned.scriptVariants()
        wanted += query.scriptVariants()
        // Chinese, Japanese or Korean words alone, when the title or artist adds a translation.
        var heads: [TrackQuery] = []
        for seed in [query, cleaned] {
            if let head = seed.cjkHead() { heads.append(head) }
        }
        for head in heads {
            wanted.append(head)
            wanted += head.scriptVariants()
        }
        var variants: [TrackQuery] = []
        for candidate in wanted where !variants.contains(candidate) {
            variants.append(candidate)
        }

        for variant in variants {
            // A timed copy whose length is not a close match: lyrics are timed against one
            // particular recording, and a copy that is a second or two longer or shorter than
            // the song playing usually has a different start, so every line comes early or late.
            var offered: LRCLIBRecord?
            if let record = try await get(variant), record.hasContent {
                if record.hasSynced {
                    if LyricsProvider.lengthFits(record, variant) { return await agreed(record, variant) }
                    offered = record
                } else {
                    _ = settle(record)
                }
            }
            let results = try await search(title: variant.title, artist: variant.artist, query: nil)
            let best = LyricsProvider.pickBest(results, for: variant)
            trace.append(best.map { "  best: \(Self.describe($0)) (playing: \(Int(variant.duration)) s)" }
                ?? "  nothing within 4 s of \(Int(variant.duration)) s")
            if let offered {
                // Other uploads of the same song often exist; take one that is clearly closer
                // in length, otherwise keep the copy found first.
                if let best, best.hasSynced, LyricsProvider.isClearlyCloser(best, than: offered, to: variant) {
                    trace.append("  closer in length than #\(offered.id): using #\(best.id)")
                    return await agreed(best, variant, results: results)
                }
                return await agreed(offered, variant, results: results)
            }
            if let best, let done = settle(best) { return await agreed(done, variant, results: results) }
        }

        // Text-only lyrics for the right song are already in hand; a differently spelled
        // copy with timing is unlikely enough that it isn't worth another dozen requests.
        if let fallback, fallback.hasPlainText { return nearMatch(variants) }

        // Last resort: the artist may be spelled differently ("Eric Chou" and 周興哲), or missing.
        var tried = Set<String>()
        for variant in variants {
            let searches: [(title: String?, text: String?)] = [
                (variant.title, nil),
                (nil, "\(variant.title) \(variant.artist)"),
            ]
            for entry in searches {
                guard tried.insert("\(entry.title ?? "")|\(entry.text ?? "")").inserted else { continue }
                let results = try await search(title: entry.title, artist: nil, query: entry.text)
                let best = LyricsProvider.pickSameRecording(results, for: variant)
                trace.append(best.map { "  same recording: \(Self.describe($0))" } ?? "  no same recording")
                if let best, let done = settle(best) { return done }
            }
        }
        return nearMatch(variants)
    }

    /// A timed copy is not taken just because it was found first. Other copies of the song are
    /// compared (`results`, or one more search when not given), and if most of them agree with
    /// each other on timing and this one does not, one of theirs is used instead. A search that
    /// fails here changes nothing: the copy in hand is still a good one.
    private mutating func agreed(_ record: LRCLIBRecord, _ q: TrackQuery, results: [LRCLIBRecord]? = nil) async -> LRCLIBRecord {
        var copies = results
        if copies == nil {
            guard !Task.isCancelled, let found = try? await source.search(title: q.title, artist: q.artist, query: nil) else { return record }
            let sane = found.filter { !$0.runsPastItsLength }
            seen.append(contentsOf: sane)
            copies = sane
        }
        let pick = LyricsConsensus.pick(preferred: record, among: copies ?? [], for: q)
        if let note = pick.note { trace.append("  " + note) }
        return pick.record
    }

    /// Last choice before giving up on timed lyrics: the right song whose length is a few
    /// seconds off.
    private mutating func nearMatch(_ variants: [TrackQuery]) -> LRCLIBRecord? {
        for variant in variants {
            if let record = LyricsProvider.pickLoose(seen, for: variant) {
                let off = abs((record.duration ?? variant.duration) - variant.duration)
                trace.append("  near match: \(Self.describe(record)), \(String(format: "%.0f", off)) s off (playing: \(Int(variant.duration)) s)")
                return record
            }
        }
        return nil
    }

    /// Timed lyrics end the search. Anything else is remembered, the better kept.
    private mutating func settle(_ record: LRCLIBRecord) -> LRCLIBRecord? {
        if record.hasSynced { return record }
        if let current = fallback, current.lyricsRank <= record.lyricsRank { return nil }
        fallback = record
        return nil
    }

    private mutating func get(_ q: TrackQuery) async throws -> LRCLIBRecord? {
        try Task.checkCancellation()
        let what = "get \(Self.label(title: q.title, artist: q.artist))"
        do {
            let record = try await source.get(q)
            trace.append("\(what): \(record.map(Self.describe) ?? "not found")")
            if let record, record.runsPastItsLength {
                trace.append("  ignored #\(record.id): its lines run \(Int(record.overrun)) s past the \(Int(record.duration ?? 0)) s it lists")
                return nil
            }
            return record
        } catch {
            try failed(error, what)
            return nil
        }
    }

    private mutating func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] {
        try Task.checkCancellation()
        let what: String
        if let query {
            what = "search text \"\(query)\""
        } else {
            what = "search \(Self.label(title: title ?? "", artist: artist))"
        }
        do {
            let found = try await source.search(title: title, artist: artist, query: query)
            let records = found.filter { !$0.runsPastItsLength }
            seen.append(contentsOf: records)
            trace.append("\(what): \(found.count) result\(found.count == 1 ? "" : "s")")
            if records.count != found.count {
                let dropped = found.filter(\.runsPastItsLength).prefix(4).map { "#\($0.id) (\(Int($0.overrun)) s)" }.joined(separator: ", ")
                trace.append("    ignored \(found.count - records.count) whose lines run past the length they list: \(dropped)")
            }
            return records
        } catch {
            try failed(error, what)
            return []
        }
    }

    private mutating func failed(_ error: Error, _ what: String) throws {
        if Task.isCancelled || error is CancellationError { throw CancellationError() }
        failures += 1
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        if firstFailure == nil { firstFailure = message }
        trace.append("\(what): failed (\(message))")
        if failures >= 2 { throw TooManyFailures() }
    }

    private static func label(title: String, artist: String?) -> String {
        guard let artist, !artist.isEmpty else { return "\"\(title)\"" }
        return "\"\(title)\" by \"\(artist)\""
    }

    static func describe(_ r: LRCLIBRecord) -> String {
        let kind = r.hasSynced ? "timed" : (r.hasPlainText ? "text only" : "instrumental flag only")
        let length = r.duration.map { "\(Int($0.rounded())) s" } ?? "unknown length"
        return "#\(r.id) \"\(r.trackName ?? "?")\" by \"\(r.artistName ?? "?")\", \(kind), \(length)"
    }
}

extension Sequence where Element == LRCLIBRecord {
    /// Without the copies whose lines run past the length they list themselves (`LRCLIBRecord.runsPastItsLength`).
    public var withoutOverruns: [LRCLIBRecord] { filter { !$0.runsPastItsLength } }
}
