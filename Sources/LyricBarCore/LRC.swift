import Foundation

/// One timed line of lyrics. `id` is the line's index in its song.
public struct LyricLine: Equatable, Codable, Sendable, Identifiable {
    public let id: Int
    public let time: TimeInterval
    public let text: String

    public init(id: Int, time: TimeInterval, text: String) {
        self.id = id
        self.time = time
        self.text = text
    }
}

public enum LRC {
    /// Parses LRC text ("[mm:ss.xx] words"). Handles several timestamps on one
    /// line, enhanced `<mm:ss.xx>` word tags (stripped), and ignores metadata
    /// tags like `[ar:...]`. Blank timed lines are kept (they mark instrumental gaps).
    public static func parse(_ text: String) -> [LyricLine] {
        var entries: [(time: TimeInterval, text: String)] = []

        for rawLine in text.split(whereSeparator: { $0.isNewline }) {
            var rest = Substring(String(rawLine).trimmingCharacters(in: .whitespaces))
            var times: [TimeInterval] = []

            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                guard let t = parseTimestamp(tag) else { break }
                times.append(t)
                rest = rest[rest.index(after: close)...]
            }
            guard !times.isEmpty else { continue }

            let body = stripInlineTags(String(rest)).trimmingCharacters(in: .whitespaces)
            for t in times {
                entries.append((time: t, text: body))
            }
        }

        let sorted = entries.enumerated().sorted { a, b in
            if a.element.time != b.element.time { return a.element.time < b.element.time }
            return a.offset < b.offset
        }.map { $0.element }

        return sorted.enumerated().map { LyricLine(id: $0.offset, time: $0.element.time, text: $0.element.text) }
    }

    /// Spreads unsynced lyrics evenly over the song so something sensible can
    /// scroll by. Timing is approximate by nature.
    public static func estimate(fromPlain text: String, duration: TimeInterval) -> [LyricLine] {
        let rows = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !rows.isEmpty, duration > 0 else { return [] }

        let start = duration * 0.05
        let span = duration * 0.90
        return rows.enumerated().map { index, row in
            LyricLine(id: index, time: start + span * Double(index) / Double(rows.count), text: row)
        }
    }

    static func parseTimestamp(_ tag: Substring) -> TimeInterval? {
        var parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        // Some files write the fraction after a colon, [mm:ss:xx].
        if parts.count == 3, parts[2].allSatisfy(\.isNumber), !parts[2].isEmpty {
            parts = [parts[0], Substring("\(parts[1]).\(parts[2])")]
        }
        guard parts.count == 2,
              let minutes = Double(parts[0]),
              let seconds = Double(parts[1].replacingOccurrences(of: ",", with: "."))
        else { return nil }
        guard minutes >= 0, seconds >= 0, minutes.isFinite, seconds.isFinite else { return nil }
        return minutes * 60 + seconds
    }

    private static func stripInlineTags(_ s: String) -> String {
        s.replacingOccurrences(of: "<\\d+:\\d+(?:[.:,]\\d+)?>", with: "", options: .regularExpression)
    }
}

public enum LyricSync {
    /// How far the clock the lyrics follow is shifted: positive shows lines later. The lead
    /// pulls every line a little earlier on top of the offsets people set themselves.
    public static func offset(global: Double, track: Double, lead: Double) -> Double {
        global + track - lead
    }

    /// How long line `index` should stay up before it counts as stuck: its own length by the
    /// lyrics' timing plus some slack. Nil for the last line, which has no end to go by.
    public static func stuckAfter(index: Int, in lines: [LyricLine], slack: TimeInterval = 10) -> TimeInterval? {
        guard lines.indices.contains(index), lines.indices.contains(index + 1) else { return nil }
        return max(0, lines[index + 1].time - lines[index].time) + slack
    }

    /// Index of the last line whose time is <= `position`, or nil before the first line.
    public static func currentIndex(in lines: [LyricLine], at position: TimeInterval) -> Int? {
        guard let first = lines.first, position >= first.time else { return nil }
        var low = 0
        var high = lines.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lines[mid].time <= position {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }
}
