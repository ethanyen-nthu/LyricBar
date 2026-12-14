// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// One thing the lyrics show in turn: a sung line, or a ♪ for a stretch of music with no words.
public struct LyricItem: Equatable, Sendable {
    /// Stays the same for the same line, so a view can follow it as it moves from "next" to
    /// "now" to "before". A line's number for lines, a number far above them for a ♪ that no
    /// blank line stands for.
    public var id: Int
    /// The line's number in the lyrics. Nil for a ♪ that was worked out from the timing.
    public var line: Int?
    /// The words; empty for a ♪, which each view draws in its own way.
    public var text: String
    /// When it starts, in the lyrics' own time.
    public var time: TimeInterval
    public var isNote: Bool

    public init(id: Int, line: Int?, text: String, time: TimeInterval, isNote: Bool) {
        self.id = id
        self.line = line
        self.text = text
        self.time = time
        self.isNote = isNote
    }
}

/// The lines in the order they are shown, with a ♪ put in wherever the music plays and nobody
/// sings: before the first line, in a long gap between two lines, and after the last line.
/// Blank timed lines are already notes. The next entry is known ahead of time, so a view can
/// show the ♪ as the "next line" before it comes, rather than leaving the place empty.
public enum LyricItems {
    /// The least music, after a line is sung out, that gets a ♪ of its own.
    public static let minimumNote: TimeInterval = 4
    /// A line that is sung more slowly than the even pace it is timed at keeps its place this long.
    public static let noteDelay: TimeInterval = 0.8
    /// A sung line stays up at least this long before a ♪ replaces it, however short its words,
    /// and the ♪ has at least `shortestNote` before the next line.
    public static let shortestLine: TimeInterval = 3.2
    public static let shortestNote: TimeInterval = 3
    /// The number the id of a worked-out ♪ starts from, plus the number of the line before it.
    public static let noteIDBase = 1_000_000

    /// `withBreaks` is for lyrics whose timing is real: the notes worked out from the timing
    /// would be guesses for lyrics that are spread over the song at an even pace.
    public static func make(lines: [LyricLine], duration: TimeInterval?, withBreaks: Bool) -> [LyricItem] {
        var items: [LyricItem] = []
        func isBlank(_ line: LyricLine) -> Bool { line.text.trimmingCharacters(in: .whitespaces).isEmpty }
        if withBreaks, let first = lines.first, !isBlank(first),
           LineProgress.breakAfter(index: nil, in: lines, minimum: minimumNote) != nil {
            items.append(LyricItem(id: noteIDBase - 1, line: nil, text: "", time: -1_000_000, isNote: true))
        }
        for (i, line) in lines.enumerated() {
            if isBlank(line) {
                // Several blank lines in a row are one stretch of music.
                if items.last?.isNote == true { continue }
                items.append(LyricItem(id: i, line: i, text: "", time: line.time, isNote: true))
                continue
            }
            items.append(LyricItem(id: i, line: i, text: line.text, time: line.time, isNote: false))
            guard withBreaks, !(lines.indices.contains(i + 1) && isBlank(lines[i + 1])),
                  let gap = LineProgress.breakAfter(index: i, in: lines, duration: duration, minimum: minimumNote) else { continue }
            let at = max(gap.start + noteDelay, line.time + shortestLine)
            guard gap.end - at >= shortestNote else { continue }
            items.append(LyricItem(id: noteIDBase + i, line: nil, text: "", time: at, isNote: true))
        }
        return items
    }

    /// The entry being shown at `position`: the last one that has started, nil before the first.
    public static func index(in items: [LyricItem], at position: TimeInterval) -> Int? {
        guard let first = items.first, position >= first.time else { return nil }
        var low = 0
        var high = items.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if items[mid].time <= position { low = mid } else { high = mid - 1 }
        }
        return low
    }
}
