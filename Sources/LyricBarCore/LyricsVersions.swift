// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Mandarin or Cantonese: a song is often sung in both, with different words, at nearly the
/// same length, so a lookup by title and length cannot tell the two apart.
public enum ChineseVariety: String, Sendable, Equatable {
    case cantonese
    case mandarin
}

/// Telling apart the versions of one song's lyrics, and offering the other ones.
///
/// What can be known: a video or a copy sometimes says which language it is ("粵語版",
/// "国语", "Cantonese"), and a video's automatic captions are in the language that is spoken.
/// What cannot: nothing here hears the audio, and written Cantonese lyrics rarely use any word
/// that Mandarin lacks. So when nothing is said, the person has to be able to switch versions
/// with one click (`versions`), and the copy they pick is kept.
public enum LyricsVersions {
    public struct Version: Equatable, Sendable, Identifiable {
        /// The copy to use for this version: the one closest in length.
        public var record: LRCLIBRecord
        public var variety: ChineseVariety?
        /// The first sung line, which is what tells two versions apart at a glance.
        public var firstLine: String
        /// How many uploaded copies carry these words.
        public var copies: Int

        public var id: Int { record.id }
    }

    // MARK: What is said

    private static let cantoneseWords = ["粵語", "粤语", "粤語", "粵语", "廣東話", "广东话", "广東話", "廣东话", "cantonese"]
    private static let mandarinWords = ["國語", "国语", "國语", "国語", "普通話", "普通话", "華語", "华语", "mandarin", "putonghua"]

    /// The language a piece of text (a title, a track name, a description) says its song is in,
    /// or nil when it says none or both.
    public static func stated(in text: String) -> ChineseVariety? {
        let lower = text.lowercased()
        let cantonese = cantoneseWords.contains { lower.contains($0) }
        let mandarin = mandarinWords.contains { lower.contains($0) }
        if cantonese == mandarin { return nil }
        return cantonese ? .cantonese : .mandarin
    }

    /// The language of an automatic caption track, which YouTube makes by listening, so it is
    /// the language that is spoken. Nil for anything that is not clearly one or the other.
    public static func variety(ofSpokenCaptionLanguage code: String) -> ChineseVariety? {
        let lower = code.lowercased()
        if lower == "yue" || lower.hasPrefix("yue-") || lower == "zh-hk" || lower.hasPrefix("zh-hant-hk") { return .cantonese }
        if lower == "cmn" || lower.hasPrefix("cmn-") || lower == "zh" || lower == "zh-cn" || lower.hasPrefix("zh-hans") || lower == "zh-sg" || lower == "zh-tw" { return .mandarin }
        return nil
    }

    /// Words that spoken Cantonese has and Mandarin does not. Written lyrics seldom use them, so
    /// their absence says nothing, but three of them in one song is Cantonese.
    private static let spokenCantonese: [String] = [
        "嘅", "咗", "唔", "冇", "喺", "佢", "哋", "啲", "嘢", "咁", "嚟", "嗰", "咩", "乜", "睇", "畀", "俾",
        "瞓", "諗", "搵", "攞", "邊度", "點解", "而家", "依家", "鍾意", "幾多", "恤衫", "啱", "噏", "囉", "喎", "嘞", "噃", "㗎", "咪", "掂", "嘥",
    ]

    /// Cantonese by the words of the lyrics themselves; nil when they show nothing.
    public static func variety(ofLyrics text: String) -> ChineseVariety? {
        var hits = 0
        for word in spokenCantonese {
            hits += text.components(separatedBy: word).count - 1
            if hits >= 3 { return .cantonese }
        }
        return nil
    }

    /// What a copy says about itself: its track or album name first, then its words.
    public static func variety(of record: LRCLIBRecord) -> ChineseVariety? {
        if let named = stated(in: [record.trackName, record.albumName].compactMap { $0 }.joined(separator: " ")) { return named }
        return variety(ofLyrics: record.syncedLyrics ?? record.plainLyrics ?? "")
    }

    // MARK: Versions

    /// The distinct versions of the lyrics for the song playing, `chosen` among them: copies
    /// of the same song by the same artist at about the song's length, grouped by their words.
    /// `chosen` comes first. Copies whose words are mostly the same are one version.
    public static func versions(
        of chosen: LRCLIBRecord,
        among records: [LRCLIBRecord],
        duration: Double
    ) -> [Version] {
        let anchor = chosen.duration ?? duration
        let allowance = max(6, min(12, (duration > 0 ? duration : anchor) * 0.05))
        let reference = duration > 0 ? duration : anchor
        let wantArtist = ChineseScript.matchKey(chosen.artistName ?? "")
        let wantName = baseName(chosen.trackName ?? "")

        // Copies by an artist who is not plainly this one (the name written another way, as in
        // "Jess Lee" and "Li Jiawei") only count when their words are one of the versions found.
        var pool: [LRCLIBRecord] = []
        var otherArtists: [LRCLIBRecord] = []
        var seen = Set<Int>()
        for record in [chosen] + records where record.hasSynced && seen.insert(record.id).inserted {
            if record.id != chosen.id {
                guard related(baseName(record.trackName ?? ""), wantName) else { continue }
                guard let length = record.duration, abs(length - reference) <= allowance else { continue }
                if !artistsCompatible(ChineseScript.matchKey(record.artistName ?? ""), wantArtist) {
                    otherArtists.append(record)
                    continue
                }
            }
            pool.append(record)
        }

        struct Group {
            var records: [LRCLIBRecord]
            var grams: Set<String>
        }
        var groups: [Group] = []
        func place(_ record: LRCLIBRecord, startNew: Bool) {
            let grams = bigrams(of: record.syncedLyrics ?? "")
            guard !grams.isEmpty else { return }
            if let index = groups.firstIndex(where: { similarity($0.grams, grams) >= 0.5 }) {
                groups[index].records.append(record)
            } else if startNew {
                groups.append(Group(records: [record], grams: grams))
            }
        }
        for record in pool { place(record, startNew: true) }
        for record in otherArtists { place(record, startNew: false) }

        var made: [(version: Version, isCurrent: Bool)] = groups.map { group in
            let best = group.records.min { a, b in
                let ga = abs((a.duration ?? reference) - reference)
                let gb = abs((b.duration ?? reference) - reference)
                if ga != gb { return ga < gb }
                return a.id < b.id
            } ?? group.records[0]
            // A copy that says its language outweighs the words, which seldom show it.
            let named = group.records.compactMap { stated(in: [$0.trackName, $0.albumName].compactMap { $0 }.joined(separator: " ")) }
            let language = named.first ?? group.records.compactMap { variety(ofLyrics: $0.syncedLyrics ?? "") }.first
            let version = Version(record: best, variety: language, firstLine: firstSungLine(best), copies: group.records.count)
            return (version, group.records.contains { $0.id == chosen.id })
        }
        // The one in use first, then the ones most copies carry.
        made.sort { a, b in
            if a.isCurrent != b.isCurrent { return a.isCurrent }
            if a.version.copies != b.version.copies { return a.version.copies > b.version.copies }
            return a.version.record.id < b.version.record.id
        }
        return made.map { $0.version }
    }

    /// Other lyrics that could be the ones sung when `current` do not fit what is heard: copies of a song of this name, by whoever
    /// and of whatever length, each with words or a timing of its own. A cover or a live version is often filed under its singer
    /// and with its own pauses. The likeliest first: the same artist, then what most copies agree on. Hearing decides.
    public static func toHear(insteadOf current: LRCLIBRecord, names: [String], among records: [LRCLIBRecord], limit: Int = 8) -> [LRCLIBRecord] {
        let wanted = Set((names + [current.trackName ?? ""]).map(baseName).filter { $0.count >= 2 })
        let artist = ChineseScript.matchKey(current.artistName ?? "")
        func lines(_ record: LRCLIBRecord) -> [(text: String, time: Double)] {
            LRC.parse(record.syncedLyrics ?? "").map { (ChineseScript.matchKey($0.text), $0.time) }.filter { !$0.0.isEmpty }
        }
        var groups: [(record: LRCLIBRecord, lines: [(text: String, time: Double)], copies: Int, isSameArtist: Bool)] = []
        let own = lines(current)
        var seen: Set<Int> = [current.id]
        for record in records where record.hasSynced && seen.insert(record.id).inserted {
            guard wanted.contains(where: { baseName(record.trackName ?? "") == $0 }) else { continue }
            let mine = lines(record)
            guard mine.count >= 8, !isSameCopy(own, mine) else { continue }
            let isSameArtist = artistsCompatible(ChineseScript.matchKey(record.artistName ?? ""), artist)
            if let n = groups.firstIndex(where: { isSameCopy($0.lines, mine) }) {
                groups[n].copies += 1
                if isSameArtist { groups[n].isSameArtist = true }
            } else {
                groups.append((record, mine, 1, isSameArtist))
            }
        }
        return groups.enumerated().sorted { a, b in
            if a.element.isSameArtist != b.element.isSameArtist { return a.element.isSameArtist }
            if a.element.copies != b.element.copies { return a.element.copies > b.element.copies }
            return a.offset < b.offset
        }.prefix(limit).map(\.element.record)
    }

    /// The same words at the same times, apart from all of them being earlier or later.
    static func isSameCopy(_ a: [(text: String, time: Double)], _ b: [(text: String, time: Double)]) -> Bool {
        // A line that comes back is compared with the same time it comes.
        func numbered(_ lines: [(text: String, time: Double)]) -> [String: Double] {
            var counts: [String: Int] = [:], out: [String: Double] = [:]
            for line in lines {
                counts[line.text, default: 0] += 1
                out["\(line.text)#\(counts[line.text] ?? 0)"] = line.time
            }
            return out
        }
        let one = numbered(a), other = numbered(b)
        let moves = one.compactMap { key, time in other[key].map { $0 - time } }.sorted()
        guard moves.count * 10 >= max(a.count, b.count) * 6, !moves.isEmpty else { return false }
        let middle = moves[moves.count / 2]
        return moves.filter { abs($0 - middle) < 1 }.count * 10 >= moves.count * 8
    }

    /// Of the versions in `choices`, the one to use when the video says it is `wanted`: the
    /// version whose copies say they are that language, or failing that one that is not said to
    /// be the other. Nil when `current` already fits or nothing better is there.
    public static func preferred(
        _ wanted: ChineseVariety,
        current: LRCLIBRecord,
        among choices: [Version]
    ) -> Version? {
        guard let used = choices.first(where: { $0.record.id == current.id }) ?? choices.first else { return nil }
        if used.variety == wanted { return nil }
        if let exact = choices.first(where: { $0.variety == wanted }) { return exact }
        if used.variety != nil, let neutral = choices.first(where: { $0.variety == nil }) { return neutral }
        return nil
    }

    /// The version after `current` in `choices`, wrapping round.
    public static func next(after current: LRCLIBRecord, in choices: [Version]) -> Version? {
        guard choices.count > 1 else { return nil }
        let index = choices.firstIndex { $0.record.id == current.id } ?? 0
        return choices[(index + 1) % choices.count]
    }

    /// The names to search for when looking for the other versions of a song: the title as it
    /// is, without notes in brackets, without a Latin word added after Chinese ("甲乙丙丁Strangers"
    /// is also "甲乙丙丁"), and in both Chinese scripts.
    public static func searchNames(for title: String) -> [String] {
        var names = [title]
        var plain = title
        for (open, close) in [("(", ")"), ("（", "）"), ("[", "]"), ("【", "】")] {
            while let start = plain.range(of: open), let end = plain.range(of: close, range: start.upperBound..<plain.endIndex) {
                plain.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        plain = plain.trimmingCharacters(in: .whitespaces)
        names.append(plain)
        // "甲乙丙丁Strangers": the Latin letters at the end.
        var trimmed = plain
        while let last = trimmed.unicodeScalars.last, last.isASCII, CharacterSet.alphanumerics.contains(last) || last == " " {
            trimmed.unicodeScalars.removeLast()
        }
        trimmed = trimmed.trimmingCharacters(in: .whitespaces)
        if trimmed.count >= 2, ChineseScript.containsHan(trimmed) { names.append(trimmed) }
        for name in names where ChineseScript.containsHan(name) {
            names.append(ChineseScript.convert(name, .toSimplified))
            names.append(ChineseScript.convert(name, .toTraditional))
        }
        var seen = Set<String>()
        return names.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    // MARK: Helpers

    /// The first line that is sung, without its time.
    public static func firstSungLine(_ record: LRCLIBRecord) -> String {
        for line in LRC.parse(record.syncedLyrics ?? "") {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return ""
    }

    /// A track name without notes in brackets ("(粵語版)", "(你我怎么两清)"), in one script.
    static func baseName(_ name: String) -> String {
        var text = name
        for (open, close) in [("(", ")"), ("（", "）"), ("[", "]"), ("【", "】"), ("「", "」")] {
            while let start = text.range(of: open), let end = text.range(of: close, range: start.upperBound..<text.endIndex) {
                text.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        return ChineseScript.matchKey(text)
    }

    /// One name is the other with something added or left off ("甲乙丙丁" and "甲乙丙丁Strangers").
    private static func related(_ a: String, _ b: String) -> Bool {
        guard a.count >= 2, b.count >= 2 else { return false }
        return a == b || a.contains(b) || b.contains(a)
    }

    /// The same artist, or artists written in different scripts ("Jia Wei Li - Topic", "李佳薇"),
    /// which cannot be compared by their letters.
    private static func artistsCompatible(_ a: String, _ b: String) -> Bool {
        if a.isEmpty || b.isEmpty { return true }
        if a.contains(b) || b.contains(a) { return true }
        return ChineseScript.containsHan(a) != ChineseScript.containsHan(b)
    }

    private static func bigrams(of lrc: String) -> Set<String> {
        let words = LRC.parse(lrc).map { ChineseScript.matchKey($0.text) }.joined()
        let characters = Array(words)
        guard characters.count >= 2 else { return [] }
        var out = Set<String>()
        for i in 0..<(characters.count - 1) { out.insert(String(characters[i...i + 1])) }
        return out
    }

    private static func similarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        let union = a.union(b).count
        return union == 0 ? 0 : Double(a.intersection(b).count) / Double(union)
    }
}
