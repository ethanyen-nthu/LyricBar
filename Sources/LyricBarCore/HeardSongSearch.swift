// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Looks for the song that is playing by the words heard in it (`HeardSong`): what to ask the lyric database for next,
/// and which of the lyrics that came back are the ones being sung.
public struct HeardSongSearch: Sendable {
    /// One question for the database. One of the two is there, or both.
    public struct Question: Hashable, Sendable {
        public var title: String?
        public var artist: String?
    }

    public struct Found: Equatable, Sendable {
        public var record: LRCLIBRecord
        public var match: HeardSong.Match
    }

    /// Words heard longer ago than this can belong to another song of a long video.
    public static let reach = 330.0
    /// So many questions for one song at most.
    public static let mostQuestions = 24

    private var names: [String]
    private let artist: String?
    private var asked: Set<Question> = []
    private var spent = 0
    private var pool: [(record: LRCLIBRecord, lines: [(time: Double, text: String)], isTimed: Bool)] = []
    private var known: Set<Int> = []

    /// `names`: what the song could be called, going by its title. `artist`: who is thought to sing.
    public init(names: [String] = [], artist: String? = nil) {
        self.names = names.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let singer = (artist ?? "").trimmingCharacters(in: .whitespaces)
        self.artist = singer.isEmpty ? nil : singer
    }

    public var count: Int { pool.count }

    /// The lyrics with times among them.
    public var timed: [LRCLIBRecord] { pool.filter(\.isTimed).map(\.record) }

    /// Whether there are lyrics of a song with this name already.
    public func has(_ title: String) -> Bool {
        let key = ChineseScript.matchKey(title)
        return pool.contains { ChineseScript.matchKey($0.record.trackName ?? "") == key }
    }

    /// Another song may have begun: as many questions again.
    public mutating func goOn() { spent = 0 }

    /// What to ask next, at most `limit` questions, each only once.
    public mutating func next(after heard: [CaptionWord], limit: Int = 4) -> [Question] {
        var wanted: [Question] = []
        if let artist {
            for name in names.prefix(2) { wanted.append(Question(title: name, artist: artist)) }
            wanted.append(Question(artist: artist))
        }
        for name in names.prefix(4) { wanted.append(Question(title: name)) }
        for title in HeardSong.titles(recent(heard)) {
            // Who sings is often known when the song is not.
            if let artist { wanted.append(Question(title: title, artist: artist)) }
            wanted.append(Question(title: title))
        }
        var out: [Question] = []
        for question in wanted where out.count < limit && spent < Self.mostQuestions && !asked.contains(question) {
            asked.insert(question)
            spent += 1
            out.append(question)
        }
        return out
    }

    public mutating func add(_ records: [LRCLIBRecord]) {
        for record in records where !known.contains(record.id) && record.instrumental != true {
            known.insert(record.id)
            let timed = record.hasSynced ? LRC.parse(record.syncedLyrics ?? "").map { (time: $0.time, text: $0.text) } : []
            if timed.count >= 6 {
                pool.append((record, timed, true))
            } else {
                let plain = TextLyrics.lines(in: record.plainLyrics ?? "")
                if plain.count >= 6 { pool.append((record, plain.map { (time: 0, text: $0) }, false)) }
            }
        }
    }

    private func recent(_ heard: [CaptionWord], _ reach: Double = reach) -> [CaptionWord] {
        guard let last = heard.last?.time else { return [] }
        return heard.filter { $0.time > last - reach }
    }

    /// The lyrics that say what was heard, if any surely do: the ones with the most words of it, and with times if those do as well.
    public func found(in heard: [CaptionWord], reach: Double = reach) -> Found? {
        let heard = recent(heard, reach)
        guard heard.count >= 12 else { return nil }
        var best: Found?
        for (record, lines, isTimed) in pool {
            guard let match = HeardSong.match(heard, with: lines, isTimed: isTimed), match.isSure else { continue }
            func worth(_ one: HeardSong.Match) -> Double { Double(one.words) * (one.shift == nil ? 0.8 : 1) }
            if let best, worth(best.match) >= worth(match) { continue }
            best = Found(record: record, match: match)
        }
        return best
    }
}

extension LRCLIBRecord {
    /// The same lyrics with every time `seconds` later. Lines that would come before the start come at it.
    public func moved(by seconds: Double) -> LRCLIBRecord {
        guard let text = syncedLyrics, !text.isEmpty, abs(seconds) >= 0.01 else { return self }
        let rows = text.components(separatedBy: "\n").map { row -> String in
            WordRetiming.shifted(row, by: seconds) ?? "[00:00.00]" + WordRetiming.stripTags(row)
        }
        return LRCLIBRecord(id: id, trackName: trackName, artistName: artistName, albumName: albumName, duration: duration,
                            instrumental: instrumental, plainLyrics: plainLyrics, syncedLyrics: rows.joined(separator: "\n"))
    }
}

/// A song that was found by its words somewhere in a long video that has no list of its songs.
public struct HeardSpan: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var title: String
    public var artist: String
    /// Where its lyrics count from: where it started when it was found, whatever has taken a part of it since.
    public var origin: Double

    public init(start: Double, end: Double, title: String, artist: String) {
        self.start = start
        origin = start
        self.end = end
        self.title = title
        self.artist = artist
    }

    /// Where `record` is in the video when its lines are sung `shift` later than their times; nil when that cannot be a song.
    public static func of(_ record: LRCLIBRecord, shift: Double, videoLength: Double) -> HeardSpan? {
        let last = record.lastLineTime ?? 0
        let length = max(record.duration ?? 0, last + 8)
        let start = max(0, shift), end = min(videoLength, shift + length)
        guard length >= 45, end - start >= 45, let title = record.trackName, !title.isEmpty else { return nil }
        return HeardSpan(start: start, end: end, title: title, artist: record.artistName ?? "")
    }

    /// The spans with a new one among them. Two songs do not play at once: the one that was there gives way where they overlap.
    public static func adding(_ new: HeardSpan, to spans: [HeardSpan]) -> [HeardSpan] {
        var out: [HeardSpan] = []
        for var old in spans {
            // The same song found again, perhaps a little elsewhere.
            if min(old.end, new.end) - max(old.start, new.start) > 0.5 * min(old.end - old.start, new.end - new.start) { continue }
            if old.start < new.start, old.end > new.start { old.end = new.start }
            if old.start >= new.start, old.start < new.end { old.start = new.end }
            if old.end - old.start >= 20 { out.append(old) }
        }
        out.append(new)
        return out.sorted { $0.start < $1.start }
    }

    /// The song at a place in the video, and its name for the rest of the app.
    public static func at(_ position: Double, in spans: [HeardSpan]) -> HeardSpan? {
        spans.first { position >= $0.start && position < $0.end }
    }

    public var key: String { "h\(Int(origin))" }
}
