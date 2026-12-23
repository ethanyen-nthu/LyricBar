// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Finds settings by what a person types: words of the setting's name, other words for the same thing
/// ("headphones" for the output), in any order, with a slip of a letter forgiven, and in either Chinese script.
public enum SettingsSearch {
    /// What one setting can be found by.
    public struct Entry: Equatable, Sendable {
        /// Its name, as shown and in English.
        public var titles: [String]
        /// Other words for it.
        public var words: [String]
        /// The page and group it is in.
        public var places: [String]

        public init(titles: [String], words: [String] = [], places: [String] = []) {
            self.titles = titles
            self.words = words
            self.places = places
        }
    }

    /// Words that say nothing about which setting is meant.
    private static let filler: Set<String> = [
        "a", "an", "the", "to", "of", "in", "on", "my", "i", "is", "do", "how", "can", "and", "or", "for", "me", "it",
        "change", "set", "setting", "settings", "turn", "make", "option", "options", "where", "what",
    ]

    /// The positions of the entries that match, best first; between equals the shorter name.
    public static func find(_ query: String, in entries: [Entry]) -> [Int] {
        let whole = fold(query)
        var tokens = words(of: whole)
        let telling = tokens.filter { !filler.contains($0) }
        if !telling.isEmpty { tokens = telling }
        guard !tokens.isEmpty else { return [] }
        var scored: [(index: Int, score: Int, length: Int)] = []
        for (index, entry) in entries.enumerated() {
            let titles = entry.titles.map(fold)
            let titleWords = titles.flatMap(words)
            let others = entry.words.map(fold)
            let otherWords = others.flatMap(words)
            let places = entry.places.map(fold)
            var total = 0
            for token in tokens {
                let best = score(token, titles: titles, titleWords: titleWords, others: others, otherWords: otherWords, places: places)
                guard best > 0 else { total = 0; break }
                total += best
            }
            guard total > 0 else { continue }
            if titles.contains(whole) { total += 200 } else if titles.contains(where: { $0.hasPrefix(whole) }) { total += 60 }
            // Between equals the shorter name is the closer one: "Equalizer" before "Apple Music's equalizer".
            scored.append((index, total, titles.map { words(of: $0).count }.min() ?? 0))
        }
        return scored.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.length != $1.length ? $0.length < $1.length : $0.index < $1.index
        }.map(\.index)
    }

    private static func score(_ token: String, titles: [String], titleWords: [String], others: [String], otherWords: [String], places: [String]) -> Int {
        if titleWords.contains(token) { return 110 }
        if titleWords.contains(where: { $0.hasPrefix(token) }) { return 100 }
        if otherWords.contains(token) { return 80 }
        // Inside a word only from two letters on (one letter is inside nearly everything), or for a Chinese character.
        let telling = token.count >= 2 || token.unicodeScalars.contains { $0.value >= 0x2E80 }
        if telling, titles.contains(where: { $0.contains(token) }) { return 75 }
        if otherWords.contains(where: { $0.hasPrefix(token) }) { return 60 }
        if telling, others.contains(where: { $0.contains(token) }) { return 40 }
        if telling, places.contains(where: { words(of: $0).contains { $0.hasPrefix(token) } || (token.unicodeScalars.first?.value ?? 0) >= 0x2E80 && $0.contains(token) }) { return 25 }
        guard token.count >= 4 else { return 0 }
        let slips = token.count >= 7 ? 2 : 1
        if titleWords.contains(where: { isClose(token, $0, within: slips) }) { return 20 }
        if otherWords.contains(where: { isClose(token, $0, within: slips) }) { return 15 }
        return 0
    }

    /// Lower case, without accents or full-width forms, and in simplified characters.
    static func fold(_ text: String) -> String {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en"))
        let simplified = plain.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? plain
        return simplified.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func words(of text: String) -> [String] {
        text.split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// Whether `typed` is `word`, or its beginning, but for a few letters wrong, missing, extra or swapped.
    static func isClose(_ typed: String, _ word: String, within limit: Int) -> Bool {
        let a = Array(typed)
        guard word.count >= a.count - limit, a.first == word.first else { return false }
        for length in max(1, a.count - limit)...(a.count + limit) where length <= word.count {
            if distance(a, Array(word.prefix(length))) <= limit { return true }
        }
        return false
    }

    /// The number of single-letter changes between two words, counting two letters swapped as one.
    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var rows = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { rows[i][0] = i }
        for j in 0...b.count { rows[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                rows[i][j] = min(rows[i - 1][j] + 1, rows[i][j - 1] + 1, rows[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    rows[i][j] = min(rows[i][j], rows[i - 2][j - 2] + 1)
                }
            }
        }
        return rows[a.count][b.count]
    }
}
