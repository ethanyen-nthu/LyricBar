// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Finds out which song is playing from words heard in it, for when its name leads to no lyrics: a long video
/// without a list, a title nobody can read, a wrong artist.
///
/// Speech recognition gets many sung words wrong, but not all. Songs mostly say their own name, and more than once, so
/// what is heard again and again is searched for as a title. What comes back is only believed when its lyrics say what was
/// heard: several words in a row, in several places, in the same order and at the same distance in time.
public enum HeardSong {
    /// How well some lyrics say what was heard.
    public struct Match: Equatable, Sendable {
        /// Heard words that are in runs the lyrics have too, and their share of all that were heard in that part.
        public var words: Int
        public var share: Double
        /// How many separate runs there are, and how many of them ask for the same place.
        public var runs: Int
        public var agreeing: Int
        /// How much later the lines are sung than their times. Nil for lyrics without times.
        public var shift: Double?

        /// Measured on 11 songs that are hard to hear, with a small recognizer: see `HeardSongTests`.
        public var isSure: Bool { words >= 12 && runs >= 3 && share >= 0.12 && (shift == nil || (agreeing >= 3 && agreeing * 2 >= runs)) }
    }

    /// The pieces that are compared: a word of letters, or one Chinese or Japanese character.
    static func pieces(_ text: String) -> [String] {
        var out: [String] = [], word = ""
        let folded = text.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        let plain = ChineseScript.convert(folded, .toSimplified)
        func end() { if !word.isEmpty { out.append(word); word = "" } }
        for character in plain {
            if ChineseScript.containsHan(String(character)) || ("\u{3040}"..."\u{30FF}").contains(character) {
                end()
                out.append(String(character))
            } else if character.isLetter || character.isNumber {
                word.append(character)
            } else if character != "'" && character != "’" {
                end()
            }
        }
        end()
        return out
    }

    private static func isWide(_ piece: String) -> Bool { piece.count == 1 && (piece.unicodeScalars.first?.value ?? 0) > 0x2FFF }

    /// Compares what was heard with lyrics. `isTimed` is false for lyrics that are text only.
    public static func match(_ heard: [CaptionWord], with lines: [(time: Double, text: String)], isTimed: Bool) -> Match? {
        var said: [(piece: String, time: Double)] = []
        for word in heard { for piece in pieces(word.text) { said.append((piece, word.time)) } }
        var sung: [(piece: String, time: Double)] = []
        for (n, line) in lines.enumerated() {
            let parts = pieces(line.text), end = min(line.time + 6, n + 1 < lines.count ? lines[n + 1].time : line.time + 4)
            for (i, piece) in parts.enumerated() { sung.append((piece, line.time + max(0, end - line.time) * Double(i) / Double(max(1, parts.count)))) }
        }
        guard said.count >= 8, sung.count >= 8 else { return nil }
        // Where each three pieces in a row are in the lyrics.
        var places: [String: [Int]] = [:]
        for i in 0..<(sung.count - 2) { places[sung[i].piece + " " + sung[i + 1].piece + " " + sung[i + 2].piece, default: []].append(i) }
        var used = [Bool](repeating: false, count: said.count)
        var runs: [(from: Int, length: Int, offs: [Double])] = []
        var i = 0
        while i + 2 < said.count {
            guard let starts = places[said[i].piece + " " + said[i + 1].piece + " " + said[i + 2].piece] else { i += 1; continue }
            // The longest run from here, and every place it could be.
            var best = 3
            for start in starts {
                var n = 3
                while i + n < said.count, start + n < sung.count, said[i + n].piece == sung[start + n].piece { n += 1 }
                best = max(best, n)
            }
            let wide = said[i..<(i + best)].filter { isWide($0.piece) }.count
            // "I want to" says nothing. Neither do four Chinese characters in a row that are one word and a half.
            let different = Set(said[i..<(i + best)].map(\.piece)).count
            let letters = said[i..<(i + best)].reduce(0) { $0 + $1.piece.count }
            guard wide >= 4 || wide == 0 && (best >= 4 && letters >= 12 && different >= 3 || letters >= 15 && different >= 3) else { i += 1; continue }
            for k in i..<(i + best) { used[k] = true }
            runs.append((i, best, starts.map { said[i].time - sung[$0].time }))
            i += best
        }
        guard !runs.isEmpty else { return nil }
        // Only the part of what was heard that the runs cover: the rest can belong to the song before or after.
        let first = runs[0].from, last = runs[runs.count - 1].from + runs[runs.count - 1].length
        let words = used.filter { $0 }.count
        var shift: Double?, agreeing = 0
        if isTimed {
            var all: [Double] = []
            for run in runs { all += run.offs }
            func near(_ off: Double) -> Int { runs.filter { $0.offs.contains { abs($0 - off) < 2 } }.count }
            if let at = all.max(by: { near($0) < near($1) }) {
                var close: [Double] = []
                for run in runs {
                    let off: Double = run.offs.min(by: { (a: Double, b: Double) -> Bool in abs(a - at) < abs(b - at) }) ?? .infinity
                    if abs(off - at) < 2 { close.append(off) }
                }
                close.sort()
                shift = close[close.count / 2]
                agreeing = close.count
            }
        }
        return Match(words: words, share: Double(words) / Double(max(1, last - first)), runs: runs.count, agreeing: agreeing, shift: shift)
    }

    private static let common: Set<String> = [
        "i", "you", "the", "a", "an", "and", "to", "of", "in", "on", "it", "is", "my", "me", "your", "we", "be", "that", "this", "for", "im", "so", "oh",
        "all", "with", "was", "are", "do", "dont", "but", "just", "what", "know", "like", "got", "get", "no", "yeah", "can", "its", "if", "up", "out",
        "when", "now", "have", "not", "one", "at", "they", "he", "she", "her", "him", "as", "were", "go", "gonna", "wanna", "cant", "ill", "ive", "youre", "或", "的", "我", "你", "是", "了", "在", "不",
    ]

    /// What to search for as the title of the song, the likeliest first: what was heard several times.
    public static func titles(_ heard: [CaptionWord], limit: Int = 8) -> [String] {
        let said = heard.flatMap { word in pieces(word.text).map { (piece: $0, time: word.time) } }
        guard said.count >= 6 else { return [] }
        var counts: [[String]: (count: Int, last: Int)] = [:]
        for length in 1...6 {
            guard said.count >= length else { break }
            for i in 0...(said.count - length) {
                let part = said[i..<(i + length)].map(\.piece)
                guard said[i + length - 1].time - said[i].time < 8 else { continue }
                // Not the same place counted twice, as in "la la la".
                if let known = counts[part] { if i - known.last >= length { counts[part] = (known.count + 1, i) } } else { counts[part] = (1, i) }
            }
        }
        func worth(_ part: [String], _ count: Int) -> Double {
            let wide = part.allSatisfy(isWide)
            let telling = part.filter { !common.contains($0) }.count
            guard telling > 0, wide ? part.count >= 2 : (part.count >= 2 || part[0].count >= 5) else { return 0 }
            guard count >= 2 else { return 0 }
            let length = wide ? [0, 0, 1, 1.4, 1.5, 1.4, 1.2][part.count] : [0, 0.6, 1.2, 1.4, 1.3, 1.1, 0.9][part.count]
            return Double(min(count, 8)) * length * (0.5 + 0.5 * Double(telling) / Double(part.count)) * (Set(part).count == 1 && part.count > 1 ? 0.4 : 1)
        }
        var ranked: [(part: [String], worth: Double)] = []
        for (part, found) in counts {
            let much = worth(part, found.count)
            if much > 0 { ranked.append((part, much)) }
        }
        ranked.sort { one, two in one.worth != two.worth ? one.worth > two.worth : one.part.joined() < two.part.joined() }
        var out: [[String]] = []
        for one in ranked {
            // "paper moon" after "the paper moon" finds the same songs.
            let telling = one.part.filter { !common.contains($0) }
            if out.contains(where: { $0.filter { !common.contains($0) } == telling }) { continue }
            out.append(one.part)
            if out.count == limit { break }
        }
        return out.map { $0.allSatisfy(isWide) ? $0.joined() : $0.joined(separator: " ") }
    }
}
