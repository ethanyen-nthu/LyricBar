// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Lyrics that are text only: which of their lines are sung, and what they are once a song has been heard with them.
public enum TextLyrics {
    /// The lines that are sung, without headings ("[Chorus]"), credits and notes.
    public static func lines(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { isSung($0) }
    }

    static func isSung(_ line: String) -> Bool {
        guard line.contains(where: \.isLetter), !KRC.isCredit(line) else { return false }
        if let first = line.first, let last = line.last, "[【(（《<".contains(first), "]】)）》>".contains(last), line.count <= 40 { return false }
        return line.lowercased().range(of: #"^(verse|pre-?chorus|chorus|bridge|intro|outro|hook|refrain|interlude|repeat|主歌|副歌|間奏|间奏|前奏)[\s\d:：.]*$"#, options: .regularExpression) == nil
    }

    /// Timed lyrics out of the text and where its words were heard. Lines hardly heard keep their place between the others.
    public static func timed(_ lines: [String], heard: [Int: WordEar.Line]) -> String? {
        var rows: [String] = []
        var last = 0.0
        for (i, text) in lines.enumerated() {
            guard let line = heard[i], let first = line.starts.first else { continue }
            let pieces = LineProgress.tokens(text)
            let start = max(last, first)
            last = start
            var row = "[" + stamp(start) + "]"
            // The end of the line before a word is no place for a tag, so a line that was hardly heard gets none.
            if line.score > -5.5, pieces.count == line.starts.count, pieces.count >= 2 {
                for (piece, at) in zip(pieces, line.starts) { row += "<" + stamp(max(start, at)) + ">" + piece }
            } else {
                row += text
            }
            rows.append(row)
        }
        return rows.count >= 8 ? rows.joined(separator: "\n") : nil
    }

    static func stamp(_ time: Double) -> String {
        let hundredths = Int((max(0, time) * 100).rounded())
        return String(format: "%02d:%02d.%02d", hundredths / 6000, hundredths / 100 % 60, hundredths % 100)
    }
}

/// Lyrics written out in the description under a video, as many labels do for their music videos.
public enum DescriptionLyrics {
    public static let recordID = -3

    private static let heading = try! NSRegularExpression(
        pattern: #"^\W*(full\s+)?(lyrics?|歌詞|歌词|가사|letras?|paroles|songtext|liedtext|testo)\b?[^\p{L}]*(lyrics?|歌詞|歌词)?\W*$"#, options: [.caseInsensitive])

    /// The words, one line each, or nil when the description holds none that can be told for sure. `han`: the song is named
    /// in Chinese or Japanese characters, so of two languages one under the other those lines are the sung ones.
    public static func find(in description: String, han: Bool) -> String? {
        let rows = description.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard rows.count >= 10 else { return nil }
        for (i, row) in rows.enumerated() where !row.isEmpty && row.count <= 30 {
            guard heading.firstMatch(in: row, range: NSRange(row.startIndex..., in: row)) != nil else { continue }
            let part = run(rows, from: i + 1)
            if part.count >= 10 { return joined(part, han: han) }
        }
        // Without a heading only a long run of short lines can be nothing else.
        var best: [String] = [], at = 0
        while at < rows.count {
            // A line on its own is a sentence about the video, not a verse.
            guard isLyric(rows[at]), at + 1 < rows.count, !rows[at + 1].isEmpty else { at += 1; continue }
            var end = at
            let part = run(rows, from: at, end: &end)
            if part.count > best.count { best = part }
            at = max(end, at + 1)
        }
        guard best.count >= 16 else { return nil }
        let lengths = best.map(\.count).sorted()
        let wide = best.joined().unicodeScalars.filter { $0.value >= 0x2E80 }.count * 2 > best.joined().count
        guard lengths[lengths.count / 2] <= (wide ? 16 : 45), lengths[lengths.count / 2] >= (wide ? 4 : 10) else { return nil }
        // Song lists, credits and thanks are runs of short lines too, but verses share words and lists have dashes or numbers.
        guard best.filter({ $0.first?.isNumber == true || $0.contains(" - ") || $0.contains(" / ") }).count * 5 < best.count else { return nil }
        return joined(best, han: han)
    }

    private static func run(_ rows: [String], from: Int) -> [String] {
        var end = from
        return run(rows, from: from, end: &end)
    }

    /// The lyric lines from here on, over the gaps between verses, until something else begins.
    private static func run(_ rows: [String], from: Int, end: inout Int) -> [String] {
        var out: [String] = []
        var empty = 0
        end = from
        while end < rows.count {
            let row = rows[end]
            if row.isEmpty {
                empty += 1
                if empty > 3, !out.isEmpty { break }
            } else if isLyric(row) {
                empty = 0
                out.append(row)
            } else if out.isEmpty ? end - from > 12 : TextLyrics.isSung(row) {
                // Credits and headings stand between verses; anything else is where the lyrics end.
                break
            }
            end += 1
        }
        return out
    }

    private static func isLyric(_ row: String) -> Bool {
        guard TextLyrics.isSung(row), !row.hasPrefix("#"), !row.contains("@"), !row.contains("©"), !row.contains("℗") else { return false }
        let lower = row.lowercased()
        for sign in ["http", "www.", ".com", "：", "▶", "►", "→", "subscribe", "spotify", "itunes", "instagram", "facebook", "youtube", "訂閱", "订阅", "數位", "数字专辑"] where lower.contains(sign) { return false }
        // "Label: name" is a credit in any language; a line of a song seldom has a colon at all.
        if row.contains(":") { return false }
        let wide = row.unicodeScalars.contains { $0.value >= 0x2E80 }
        return row.count <= (wide ? 40 : 90)
    }

    /// Of a text with its translation under each line, the lines that are sung.
    private static func joined(_ rows: [String], han: Bool) -> String? {
        func isHan(_ row: String) -> Bool { row.unicodeScalars.contains { $0.value >= 0x2E80 } }
        let wide = rows.filter(isHan).count
        var kept = rows
        if wide * 10 >= rows.count * 3, (rows.count - wide) * 10 >= rows.count * 3 { kept = rows.filter { isHan($0) == han } }
        return kept.count >= 8 ? kept.joined(separator: "\n") : nil
    }
}
