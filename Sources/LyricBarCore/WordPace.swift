// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// When each word of a line is probably sung, for lyrics that only say when the line starts.
///
/// It is a guess, but a measured one: how long a syllable, a Chinese character, a kana or a comma takes, how much the
/// last word is held, and how fast this song is sung (from how closely its lines follow each other) were fitted on half
/// of 1,508 songs whose words were timed by hand (AMLL TTML DB), and tried on the other half: half the words come within
/// 0.17 to 0.19 seconds and two in three within 0.3. An even pace, used before, had one word in ten a second off.
public enum WordPace {
    struct Weights {
        var syllable, letter, word, han, kana, small, pause, last, stretch, most, slowness, own, least: Double
    }

    static let chinese = Weights(syllable: 0.438, letter: 0.045, word: 0.366, han: 0.789, kana: 0.386, small: 0.35, pause: 1.191, last: 1.704,
                                 stretch: 1.695, most: 0.92, slowness: 0.433, own: 0.221, least: 0.015)
    static let japanese = Weights(syllable: 0.171, letter: 0.149, word: 0.421, han: 1.001, kana: 0.612, small: 0.137, pause: 0.631, last: 1.415,
                                  stretch: 1.621, most: 0.924, slowness: 0.314, own: 0.475, least: 0.478)
    static let latin = Weights(syllable: 0.368, letter: 0.105, word: 0.28, han: 0.969, kana: 0.418, small: 0.32, pause: 1.062, last: 1.664,
                               stretch: 1.478, most: 0.946, slowness: 0.405, own: 0.262, least: 0.295)

    private static let smallKana = Set("ゃゅょぁぃぅぇぉャュョァィゥェォ")

    /// `lines` with `pace` filled in for every line that has no word times of its own.
    public static func filled(_ lines: [LyricLine]) -> [LyricLine] {
        guard lines.contains(where: { $0.words.count < 2 && !$0.text.isEmpty }) else { return lines }
        let weights = self.weights(for: lines)
        var units: [[Double]] = []
        var tokens: [[String]] = []
        var slots: [Double] = []
        for (i, line) in lines.enumerated() {
            let row = LineProgress.tokens(line.text)
            tokens.append(row)
            units.append(self.units(row, weights))
            slots.append(max(0.3, (i + 1 < lines.count ? lines[i + 1].time : line.time + 6) - line.time))
        }
        // Seconds a unit takes where lines follow each other without a rest: how fast the song is sung.
        let paces = zip(units, slots).compactMap { row, slot in row.isEmpty ? nil : slot / row.reduce(0, +) }.sorted()
        guard !paces.isEmpty else { return lines }
        let at = weights.slowness * Double(paces.count - 1)
        let below = Int(at)
        let pace = paces[below] + (paces[min(below + 1, paces.count - 1)] - paces[below]) * (at - Double(below))

        return lines.enumerated().map { i, line in
            guard line.words.count < 2, tokens[i].count >= 2 else { return line }
            let total = units[i].reduce(0, +), slot = slots[i]
            var length = min(slot * weights.most, total * (weights.own * pace + (1 - weights.own) * 0.2) * weights.stretch)
            length = max(length, min(weights.least, slot * 0.98))
            var out = line
            var before = 0.0
            out.pace = zip(tokens[i], units[i]).map { token, unit in
                defer { before += unit }
                return LyricWord(time: line.time + before / total * length, text: token)
            }
            return out
        }
    }

    /// How long after its line each piece starts in the lines nobody heard yet, going by the ones that were (`heard`: when their
    /// pieces started). The lines of a verse share a melody, so one with as many syllables and as much time has the same
    /// rhythm. On 79 songs, using only what was heard before each line, 77% of the words came within 0.3 seconds
    /// of a line's start that is right, against 69% for the pace alone, and half within 0.1 instead of a third.
    static func learned(_ lines: [LyricLine], heard: [Int: [Double]]) -> [Int: [Double]] {
        let known = heard.filter { i, starts in lines.indices.contains(i) && starts.count >= 2 }
        guard !known.isEmpty else { return [:] }
        let plain = filled(lines.map { LyricLine(id: $0.id, time: $0.time, text: $0.text) })
        let weights = self.weights(for: lines)
        let units = lines.map { self.units(LineProgress.tokens($0.text), weights) }
        /// How much of the line comes before each of its pieces.
        func places(_ row: [Double]) -> [Double] {
            var sum = 0.0
            return row.map { unit in defer { sum += unit }; return sum }
        }
        let slots = lines.indices.map { max(0.3, ($0 + 1 < lines.count ? lines[$0 + 1].time : lines[$0].time + 6) - lines[$0].time) }
        let curves = known.sorted { $0.key < $1.key }.compactMap { i, starts -> (at: [Double], after: [Double], total: Double, slot: Double, text: String)? in
            guard starts.count == units[i].count else { return nil }
            return (places(units[i]), starts.map { $0 - starts[0] }, units[i].reduce(0, +), slots[i], lines[i].text)
        }
        var out: [Int: [Double]] = [:]
        for i in lines.indices where heard[i] == nil && plain[i].pace.count >= 2 && plain[i].pace.count == units[i].count {
            // The very same line, as in a chorus: just as it was sung there.
            if let same = curves.last(where: { $0.text == lines[i].text }) { out[i] = same.after; continue }
            let at = places(units[i]), total = units[i].reduce(0, +)
            let own = 0.3
            var sums = plain[i].pace.map { ($0.time - lines[i].time) * own }, weight = own
            for curve in curves {
                let longer = (curve.total - total) / 0.8, slower = log(curve.slot / slots[i]) / 0.15
                let near = exp(-0.5 * (longer * longer + slower * slower))
                guard near > 0.01, let end = curve.at.last, let last = curve.after.last else { continue }
                for (j, x) in at.enumerated() {
                    var y = last + (x - end) * last / max(end, 0.1)
                    if x <= end, let next = curve.at.firstIndex(where: { $0 >= x }) {
                        let before = max(0, next - 1), wide = curve.at[next] - curve.at[before]
                        y = curve.after[before] + (wide > 0 ? (x - curve.at[before]) / wide : 0) * (curve.after[next] - curve.after[before])
                    }
                    sums[j] += near * y
                }
                weight += near
            }
            if weight > own + 0.4 { out[i] = sums.map { $0 / weight } }
        }
        return out
    }

    /// How long after its line each piece (`LineProgress.tokens`) should start: by the pace, or by the word times the line came
    /// with where they are cut the same way. `lines` as `filled` gives them.
    public static func offsets(_ lines: [LyricLine]) -> [[Double]] {
        lines.map { line in
            let count = LineProgress.tokens(line.text).count
            for words in [line.words, line.pace] where words.count == count && count > 0 { return words.map { $0.time - words[0].time } }
            return count == 1 ? [0] : []
        }
    }

    static func weights(for lines: [LyricLine]) -> Weights {
        var kana = 0, han = 0, hangul = 0, letters = 0
        for scalar in lines.flatMap(\.text.unicodeScalars) where scalar.properties.isAlphabetic {
            letters += 1
            switch scalar.value {
            case 0x3040...0x30FF: kana += 1
            case 0x3400...0x9FFF: han += 1
            case 0xAC00...0xD7AF: hangul += 1
            default: break
            }
        }
        guard letters > 0 else { return latin }
        if hangul * 3 >= letters { var w = japanese; w.kana = 0.85; return w }
        if kana * 10 >= letters { return japanese }
        return han * 3 >= letters ? chinese : latin
    }

    static func units(_ tokens: [String], _ w: Weights) -> [Double] {
        var out = tokens.map { token -> Double in
            var han = 0, kana = 0, small = 0, letters = 0
            for character in token {
                if smallKana.contains(character) { small += 1; continue }
                guard let scalar = character.unicodeScalars.first else { continue }
                if LineProgress.isWide(scalar) {
                    if (0x3400...0x9FFF).contains(scalar.value) { han += 1 } else { kana += 1 }
                } else if character.isLetter || character.isNumber {
                    letters += 1
                }
            }
            if han + kana + small > 0 {
                return max(0.02, w.han * Double(han) + w.kana * Double(kana) + w.small * Double(small) + (token.hasSuffix(" ") ? w.pause : 0))
            }
            let pause = token.contains { ",;.!?".contains($0) } ? w.pause : 0
            guard letters > 0 else { return max(0.02, pause) }
            return w.word + w.syllable * Double(syllables(token)) + w.letter * Double(letters) + pause
        }
        if let last = out.last { out[out.count - 1] = last * w.last }
        return out
    }

    /// About how many syllables an English word has: its groups of vowels, less a silent e.
    static func syllables(_ word: String) -> Int {
        let letters = Array(word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().filter { ("a"..."z").contains($0) })
        guard !letters.isEmpty else { return 0 }
        var count = 0
        var inVowel = false
        for letter in letters {
            let vowel = "aeiouy".contains(letter)
            if vowel, !inVowel { count += 1 }
            inVowel = vowel
        }
        let text = String(letters)
        if text.hasSuffix("e"), !text.hasSuffix("le"), !text.hasSuffix("ee"), count > 1 { count -= 1 }
        if text.hasSuffix("ed"), !text.hasSuffix("ted"), !text.hasSuffix("ded"), count > 1 { count -= 1 }
        if text.hasSuffix("es"), count > 1, !["ses", "zes", "ches", "shes", "xes", "ces", "ges"].contains(where: text.hasSuffix) { count -= 1 }
        return max(1, count)
    }
}
