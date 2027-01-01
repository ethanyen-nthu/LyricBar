// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Lyrics made of a video's automatic captions, for a song that has none anywhere. YouTube's speech recognition wrote them, so
/// words are wrong now and then; each has the time it is sung. They are shown only when nothing else was found, and say what they are.
public enum AutoLyrics {
    public static let recordID = -5

    /// Shortest and sparsest captions that are worth showing: a few words in a whole song are noise, not lyrics.
    static let fewestPieces = 24, fewestPerMinute = 8.0

    /// `words` of the whole video; `start` and `length` say which part of it is the song.
    public static func record(from words: [CaptionWord], title: String, artist: String, start: Double = 0, length: Double) -> LRCLIBRecord? {
        let sung = self.sung(words).filter { $0.time >= start - 0.5 && $0.time < start + length }
            .map { CaptionWord(time: max(0, $0.time - start), text: $0.text) }
        let pieces = sung.reduce(0) { $0 + HeardSong.pieces($1.text).count }
        guard pieces >= fewestPieces, let first = sung.first, let last = sung.last, Double(pieces) >= fewestPerMinute * max(1, (last.time - first.time) / 60) else { return nil }
        let text = lines(of: sung).map { line -> String in
            stamp(line[0].time, "[", "]") + line.enumerated().map { n, word in
                let plain = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return (n > 0 && isSpaced(line[n - 1].text, plain) ? " " : "") + stamp(word.time, "<", ">") + plain
            }.joined()
        }.joined(separator: "\n")
        return LRCLIBRecord(id: recordID, trackName: title, artistName: artist, duration: length, syncedLyrics: text)
    }

    /// Without "[Music]", "(applause)", notes and ">>".
    public static func sung(_ words: [CaptionWord]) -> [CaptionWord] {
        var out: [CaptionWord] = [], depth = 0
        for word in words {
            var kept = ""
            for character in word.text {
                switch character {
                case "[", "(", "（", "【", "［": depth += 1
                case "]", ")", "）", "】", "］": depth = max(0, depth - 1)
                case "♪", "♫", "♬", "♩", ">", "<", "\u{200B}": break
                default: if depth == 0 { kept.append(character) }
                }
            }
            // A bracket that is never closed must not swallow the song.
            if depth > 0, kept.isEmpty, word.text.count > 24 { depth = 0 }
            if kept.contains(where: { $0.isLetter || $0.isNumber }) { out.append(CaptionWord(time: word.time, text: kept)) }
        }
        return out
    }

    /// Lines as a singer breathes: a new one after a pause, and before one gets too long to read, at its longest pause.
    static func lines(of words: [CaptionWord]) -> [[CaptionWord]] {
        var out: [[CaptionWord]] = [], line: [CaptionWord] = []
        func size(_ words: [CaptionWord]) -> Int { words.reduce(0) { $0 + $1.text.reduce(0) { $0 + (isWide($1) ? 2 : 1) } + 1 } }
        for word in words {
            if let last = line.last, word.time - last.time > 1.6 { out.append(line); line = [] }
            line.append(word)
            if size(line) > 44, line.count > 3 {
                var cut = line.count / 2, longest = -1.0
                for i in max(1, line.count / 3)..<line.count {
                    let pause = line[i].time - line[i - 1].time
                    if pause > longest { longest = pause; cut = i }
                }
                out.append(Array(line[..<cut]))
                line = Array(line[cut...])
            }
        }
        if !line.isEmpty { out.append(line) }
        return out
    }

    private static func isWide(_ character: Character) -> Bool {
        let value = character.unicodeScalars.first?.value ?? 0
        return value > 0x2FFF && !(0xAC00...0xD7A3).contains(value)
    }

    private static func isSpaced(_ before: String, _ after: String) -> Bool {
        let last = before.trimmingCharacters(in: .whitespacesAndNewlines).last
        return !(last.map(isWide) ?? false) || !(after.first.map(isWide) ?? false)
    }

    private static func stamp(_ time: Double, _ open: String, _ close: String) -> String {
        let hundredths = Int((max(0, time) * 100).rounded())
        return open + String(format: "%02d:%02d.%02d", hundredths / 6000, hundredths / 100 % 60, hundredths % 100) + close
    }
}
