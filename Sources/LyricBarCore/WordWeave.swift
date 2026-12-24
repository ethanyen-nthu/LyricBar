// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Puts the word times of one copy of a song's lyrics on the lines of another, word by word.
///
/// Two people never split a song into lines the same way, so comparing line with line throws away copies that say
/// the very same words. Here the words of both are laid side by side as one long text each, line breaks forgotten,
/// and every word of `base` takes the time of the word it stands next to in `candidate`.
public enum WordWeave {
    /// `base` with the time of every word `candidate` has for it, or nil when too little of the text is the same.
    ///
    /// When the two are timed alike (a steady distance apart), the candidate's times are kept, moved by that distance
    /// if it is over a second. Where they are not, each line starts when `base` says and the words after it keep the
    /// pauses they have in the candidate.
    public static func woven(_ base: LRCLIBRecord, with candidate: LRCLIBRecord) -> LRCLIBRecord? {
        guard WordTimingUpgrade.hasWords(candidate) else { return nil }
        let lines = LRC.parse(base.syncedLyrics ?? "")
        let other = LRC.parse(candidate.syncedLyrics ?? "").filter { !$0.text.isEmpty }
        let tokens = lines.map { LineProgress.tokens($0.text) }
        var folder = CharacterFolder()
        folder.learn(lines.map(\.text) + other.map(\.text))

        // Both texts as one run of letters each: where each letter of the base is, and when each of the candidate's is sung.
        var a: [UInt32] = []
        var place: [(line: Int, token: Int, letter: Int)] = []
        for (i, row) in tokens.enumerated() {
            for (j, token) in row.enumerated() {
                for (k, letter) in folder.fold(token).enumerated() {
                    a.append(letter)
                    place.append((i, j, k))
                }
            }
        }
        var b: [UInt32] = []
        var sung: [Double] = []
        for line in other {
            for (j, word) in line.words.enumerated() {
                let letters = folder.fold(word.text)
                let next = j + 1 < line.words.count ? line.words[j + 1].time : word.time + 0.4
                let step = min(max(next - word.time, 0), 0.8) / Double(max(letters.count, 1))
                for (k, letter) in letters.enumerated() {
                    b.append(letter)
                    sung.append(word.time + step * Double(k))
                }
            }
        }
        guard a.count >= 24, b.count >= 24, let partner = align(a, b) else { return nil }

        // What each line got, and when each of its words is sung in the candidate.
        var letters = [Int](repeating: 0, count: lines.count)
        var matched = [Int](repeating: 0, count: lines.count)
        var times = tokens.map { [Double?](repeating: nil, count: $0.count) }
        for (n, spot) in place.enumerated() {
            letters[spot.line] += 1
            guard partner[n] >= 0 else { continue }
            matched[spot.line] += 1
            // A word is placed by its first letter, or its second when the first is written differently.
            if spot.letter <= 1, times[spot.line][spot.token] == nil { times[spot.line][spot.token] = sung[partner[n]] }
        }
        let words = lines.indices.filter { letters[$0] > 0 }
        let good = words.filter { Double(matched[$0]) >= 0.6 * Double(letters[$0]) && times[$0].contains { $0 != nil } }
        guard good.count >= 4, Double(good.count) >= 0.4 * Double(words.count) else { return nil }

        // How far apart the two are, from the lines whose first word is known.
        let gaps = good.compactMap { i in times[i].first.flatMap { $0 }.map { $0 - lines[i].time } }.sorted()
        guard gaps.count >= 3 else { return nil }
        let middle = gaps[gaps.count / 2]
        let steady = Double(gaps.filter { abs($0 - middle) <= 1 }.count) >= 0.7 * Double(gaps.count)
        let move = abs(middle) <= 1 ? 0 : -middle

        let goodSet = Set(good)
        var starts = lines.map(\.time)
        var rows = [[Double]?](repeating: nil, count: lines.count)
        for i in good {
            guard let filled = fill(times[i], tokens: tokens[i]), let first = filled.first else { continue }
            let near = steady && abs(first - lines[i].time - middle) <= 1.5
            let shift = near ? move : lines[i].time - first
            rows[i] = filled.map { max(0, $0 + shift) }
            if near { starts[i] = max(0, first + shift) }
        }
        // Lines stay in order whatever the two copies say.
        for i in lines.indices.dropFirst() where starts[i] < starts[i - 1] {
            if goodSet.contains(i), starts[i - 1] - lines[i].time < 0.01 { starts[i] = lines[i].time } else { starts[i] = starts[i - 1] }
        }

        var out: [String] = []
        for (i, line) in lines.enumerated() {
            guard let row = rows[i], row.count == tokens[i].count, row.count >= 2 else {
                out.append("[\(stamp(starts[i]))]" + line.text)
                continue
            }
            let limit = i + 1 < lines.count ? max(starts[i], starts[i + 1] - 0.05) : .infinity
            var text = "[\(stamp(starts[i]))]"
            var before = starts[i]
            for (token, time) in zip(tokens[i], row) {
                before = min(max(time, before), limit)
                text += "<\(stamp(before))>" + token
            }
            out.append(text)
        }
        return LRCLIBRecord(
            id: candidate.id,
            trackName: base.trackName ?? candidate.trackName,
            artistName: base.artistName ?? candidate.artistName,
            albumName: base.albumName,
            duration: base.duration,
            instrumental: false,
            plainLyrics: base.plainLyrics,
            syncedLyrics: out.joined(separator: "\n")
        )
    }

    /// `candidate` itself, when the text of `base` is the same song spelled in Latin letters: nothing in the words can
    /// be compared, but the lines begin at the same moments, far more often than they would by chance.
    public static func respelled(_ base: LRCLIBRecord, with candidate: LRCLIBRecord) -> LRCLIBRecord? {
        guard WordTimingUpgrade.hasWords(candidate) else { return nil }
        let a = LRC.parse(base.syncedLyrics ?? "").filter { !$0.text.isEmpty }
        let b = LRC.parse(candidate.syncedLyrics ?? "").filter { !$0.text.isEmpty }
        guard a.count >= 12, b.count >= 12, wideShare(a) < 0.1, wideShare(b) > 0.4 else { return nil }
        let starts = b.map(\.time)
        func share(_ shift: Double) -> Double {
            Double(a.filter { line in starts.contains { abs($0 - line.time - shift) <= 0.35 } }.count) / Double(a.count)
        }
        let chance = [-7.3, -4.1, -2.3, 2.3, 4.1, 7.3].map(share).max() ?? 1
        guard share(0) >= 0.6, share(0) >= chance + 0.25 else { return nil }
        return LRCLIBRecord(
            id: candidate.id, trackName: base.trackName ?? candidate.trackName, artistName: base.artistName ?? candidate.artistName,
            albumName: base.albumName, duration: base.duration, instrumental: false, plainLyrics: nil, syncedLyrics: candidate.syncedLyrics
        )
    }

    private static func wideShare(_ lines: [LyricLine]) -> Double {
        var wide = 0, all = 0
        for scalar in lines.flatMap(\.text.unicodeScalars) where scalar.properties.isAlphabetic {
            all += 1
            if LineProgress.isWide(scalar) { wide += 1 }
        }
        return all == 0 ? 0 : Double(wide) / Double(all)
    }

    /// The times of a line's words, with the ones nobody knows put between their neighbours.
    static func fill(_ times: [Double?], tokens: [String]) -> [Double]? {
        guard let firstKnown = times.firstIndex(where: { $0 != nil }) else { return nil }
        var out = times
        let pace = 0.22
        for i in stride(from: firstKnown - 1, through: 0, by: -1) { out[i] = out[i + 1]! - pace }
        var i = firstKnown
        while i < times.count {
            guard out[i] == nil else { i += 1; continue }
            var end = i
            while end < times.count, times[end] == nil { end += 1 }
            let from = out[i - 1]!
            let to = end < times.count ? times[end]! : from + pace * Double(end - i + 1)
            for k in i..<end { out[k] = from + max(0, to - from) * Double(k - i + 1) / Double(end - i + 1) }
            i = end
        }
        var before = -Double.infinity
        return out.map { time in
            before = max(before, time!)
            return before
        }
    }

    /// For each letter of `a`, the letter of `b` it stands next to when the two are laid side by side as well as they
    /// go, or -1. Runs that agree count, scattered letters that happen to be the same do not. Nil when they are too long.
    static func align(_ a: [UInt32], _ b: [UInt32]) -> [Int]? {
        let (n, m) = (a.count, b.count)
        guard n > 0, m > 0, n * m <= 40_000_000 else { return nil }
        // 0 stop, 1 both, 2 skip a letter of a, 3 skip one of b.
        var from = [UInt8](repeating: 0, count: (n + 1) * (m + 1))
        var above = [Int32](repeating: 0, count: m + 1)
        var row = [Int32](repeating: 0, count: m + 1)
        for j in 0...m { above[j] = -Int32(j); from[j] = 3 }
        from.withUnsafeMutableBufferPointer { from in
            a.withUnsafeBufferPointer { a in
                b.withUnsafeBufferPointer { b in
                    for i in 1...n {
                        row[0] = -Int32(i)
                        let line = i * (m + 1)
                        from[line] = 2
                        let letter = a[i - 1]
                        above.withUnsafeBufferPointer { above in
                            row.withUnsafeMutableBufferPointer { row in
                                for j in 1...m {
                                    let both = above[j - 1] + (letter == b[j - 1] ? 3 : -2)
                                    let up = above[j] - 1
                                    let left = row[j - 1] - 1
                                    if both >= up, both >= left {
                                        row[j] = both
                                        from[line + j] = 1
                                    } else if up >= left {
                                        row[j] = up
                                        from[line + j] = 2
                                    } else {
                                        row[j] = left
                                        from[line + j] = 3
                                    }
                                }
                            }
                        }
                        swap(&above, &row)
                    }
                }
            }
        }
        var partner = [Int](repeating: -1, count: n)
        var (i, j) = (n, m)
        while i > 0, j > 0 {
            switch from[i * (m + 1) + j] {
            case 1:
                if a[i - 1] == b[j - 1] { partner[i - 1] = j - 1 }
                i -= 1
                j -= 1
            case 2: i -= 1
            default: j -= 1
            }
        }
        return partner
    }

    private static func stamp(_ time: Double) -> String {
        let hundredths = max(0, Int((time * 100).rounded()))
        return String(format: "%02d:%05.2f", hundredths / 6000, Double(hundredths % 6000) / 100)
    }

    /// Turns text into letters that compare the same in either Chinese script, any case and any width, without a
    /// slow conversion for every single character.
    private struct CharacterFolder {
        private var table: [Character: [UInt32]] = [:]

        mutating func learn(_ texts: [String]) {
            var han: [Character] = []
            for character in Set(texts.joined()) {
                if ChineseScript.containsHan(String(character)) {
                    han.append(character)
                } else {
                    let plain = String(character).folding(options: [.caseInsensitive, .widthInsensitive], locale: nil).lowercased()
                    table[character] = plain.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(\.value)
                }
            }
            let simplified = Array(ChineseScript.convert(String(han), .toSimplified))
            for (i, character) in han.enumerated() {
                let to = simplified.count == han.count ? simplified[i] : character
                table[character] = to.unicodeScalars.map(\.value)
            }
        }

        func fold(_ text: String) -> [UInt32] { text.flatMap { table[$0] ?? [] } }
    }
}
