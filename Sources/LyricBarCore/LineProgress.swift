import Foundation

/// How far through a line of lyrics playback is, for lighting up its words one by one.
///
/// LRCLIB's timing is per line, not per word, so this is an estimate: the line is treated as
/// sung at an even pace, a little shorter for short lines. It is meant to look right, not to
/// claim a word was sung at an exact moment. Lyrics that do carry word timing (an enhanced
/// `.lrc`) use it instead.
public enum LineProgress {
    /// Characters that are one syllable each and carry no spaces: kana, Han and Hangul.
    public static func isWide(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF66...0xFF9F:
            return true
        default:
            return false
        }
    }

    /// The line as words, each keeping the space that followed it. Wide characters are words
    /// of their own, so a Chinese or Japanese line lights up character by character.
    public static func tokens(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            if character == " " {
                if !current.isEmpty {
                    current.append(character)
                    result.append(current)
                    current = ""
                } else if !result.isEmpty, !(result[result.count - 1].hasSuffix(" ")) {
                    result[result.count - 1].append(character)
                }
                continue
            }
            if character.unicodeScalars.contains(where: isWide) {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
                result.append(String(character))
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// How long a piece of text takes to sing, in arbitrary units: letters and digits one,
    /// wide characters two and a half, spaces and punctuation a little.
    static func weight(_ text: String) -> Double {
        var total = 0.0
        for scalar in text.unicodeScalars {
            if isWide(scalar) {
                total += 2.5
            } else if CharacterSet.alphanumerics.contains(scalar) {
                total += 1
            } else {
                total += 0.3
            }
        }
        return total
    }

    /// Seconds the line is lit for, at most 92% of the time until the next line.
    static func singingSeconds(for text: String, slot: TimeInterval) -> TimeInterval {
        max(0.8, min(weight(text) * 0.12, slot * 0.92, 8))
    }

    /// 0 to 1: how much of line `index` has been sung at `position`.
    public static func fraction(index: Int, in lines: [LyricLine], at position: TimeInterval) -> Double {
        guard lines.indices.contains(index) else { return 0 }
        if lines[index].words.count >= 2 { return wordFraction(lines[index].words, at: position) }
        let start = lines[index].time
        let slot = lines.indices.contains(index + 1) ? max(0.3, lines[index + 1].time - start) : 6
        let sung = singingSeconds(for: lines[index].text, slot: slot)
        return min(max((position - start) / sung, 0), 1)
    }

    /// For a line with word timing: the share of the line's text whose words have started, just
    /// short of the next word so `litCount` lights a word exactly when its time comes.
    static func wordFraction(_ words: [LyricWord], at position: TimeInterval) -> Double {
        let total = words.reduce(0.0) { $0 + weight($1.text) }
        guard total > 0, let first = words.first, position >= first.time else { return 0 }
        var started = 0.0
        for word in words where word.time <= position { started += weight(word.text) }
        if started >= total { return 1 }
        return max(0, (started - 0.001) / total)
    }

    /// How many of the line's words are lit at this point: a word lights up when its turn begins.
    public static func litCount(tokens: [String], fraction: Double) -> Int {
        guard !tokens.isEmpty else { return 0 }
        if fraction >= 1 { return tokens.count }
        if fraction <= 0 { return 0 }
        let weights = tokens.map { weight($0) }
        let total = weights.reduce(0, +)
        guard total > 0 else { return tokens.count }
        var before = 0.0
        var count = 0
        for w in weights {
            guard before < fraction * total else { break }
            count += 1
            before += w
        }
        return count
    }
}
