// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Timing a song's lyrics by hand: the person listens and taps at the start of each line.
public enum TapSync {
    /// People tap a moment after they hear a line begin. Taking this off each tap puts the
    /// line back where it started.
    public static let reactionSeconds: TimeInterval = 0.18

    /// The words of a song to time, one entry per sung line: blank lines and the `[ti:…]`
    /// style tag lines of a lyrics file are not lines to tap.
    public static func rows(from text: String) -> [String] {
        text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { row in
                !row.isEmpty && row.range(of: #"^\[[A-Za-z]{1,8}:[^\]]*\]$"#, options: .regularExpression) == nil
            }
    }

    /// Timed lyrics as LRC text from the rows and the moment each was tapped, or nil unless
    /// every row has a tap. Taps that come out of order are held at the previous time, so the
    /// lines never run backwards.
    public static func lrc(rows: [String], taps: [TimeInterval], reaction: TimeInterval = reactionSeconds) -> String? {
        guard !rows.isEmpty, rows.count == taps.count, taps.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        var previous = 0.0
        var lines: [LyricLine] = []
        for (index, row) in rows.enumerated() {
            let time = max(previous, max(0, taps[index] - reaction))
            previous = time
            lines.append(LyricLine(id: index, time: time, text: row))
        }
        return LRCLIBPublish.syncedText(lines: lines, shift: 0)
    }
}
