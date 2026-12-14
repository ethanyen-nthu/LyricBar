// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Moves a word-timed copy of a song onto another cut of it.
///
/// Word timing is only found for the studio recording, but a music video is the same recording behind
/// an intro, and sometimes with a stretch cut or added in the middle. Lines timed against the video
/// (its own captions, or a copy somebody timed against it) say where each line stands in that video.
/// Where the same line stands in the word-timed copy, the difference is how far the video is ahead,
/// and every word of that stretch of the song moves by it. The studio's timing of the words is kept.
///
/// Nothing is guessed: the copy is moved only when most lines turn up in both at one steady
/// distance (a few groups of lines at one distance each, for a video with a cut), and the lines of one
/// group agree on it to within half a second.
public enum WordRetiming {
    /// How far apart two readings of one line may be, in seconds, and still count as the same distance.
    static let tolerance = 1.0
    /// The distances believed, in seconds the video is ahead of the studio recording.
    static let range: ClosedRange<Double> = -30...150

    /// `candidate` (word-timed, as the studio timed it) moved to the timing of `base` (timed against
    /// the video that is playing), or nil when the two do not plainly agree.
    public static func retimed(_ base: LRCLIBRecord, with candidate: LRCLIBRecord) -> LRCLIBRecord? {
        guard WordTimingUpgrade.hasWords(candidate), let text = candidate.syncedLyrics else { return nil }
        let rows = text.components(separatedBy: "\n")

        // The candidate's timed rows: where each stands in the text, when it starts, what it says.
        var timed: [(row: Int, time: Double, key: String)] = []
        for (index, raw) in rows.enumerated() {
            guard let time = leadingTime(of: raw) else { continue }
            timed.append((index, time, ChineseScript.matchKey(stripTags(raw))))
        }
        let sung = timed.indices.filter { !timed[$0].key.isEmpty }
        let anchors = LRC.parse(base.syncedLyrics ?? "")
            .map { (time: $0.time, key: ChineseScript.matchKey($0.text)) }
            .filter { !$0.key.isEmpty }
        guard anchors.count >= 4, sung.count >= 4 else { return nil }

        // For each sung line of the candidate, every distance at which the base says the same line.
        var gaps: [Int: [Double]] = [:]
        for j in sung {
            let found = anchors.filter { same(timed[j].key, $0.key) }.map { $0.time - timed[j].time }.filter { range.contains($0) }
            if !found.isEmpty { gaps[j] = found }
        }

        // The distances the lines agree on, the most popular first. A line sung again (a chorus) turns
        // up at several distances, so its one vote is shared out.
        var distances: [Double] = []
        var unplaced = sung.filter { gaps[$0] != nil }
        for _ in 0..<4 {
            var bins: [Int: Double] = [:]
            for j in unplaced {
                let found = gaps[j] ?? []
                for gap in found { bins[Int(gap.rounded()), default: 0] += 1 / Double(found.count) }
            }
            func weight(_ bin: Int) -> Double { (bins[bin - 1] ?? 0) + (bins[bin] ?? 0) + (bins[bin + 1] ?? 0) }
            guard let top = bins.keys.max(by: { a, b in
                let (wa, wb) = (weight(a), weight(b))
                return wa != wb ? wa < wb : a > b
            }) else { break }
            let rough = nearestGaps(of: unplaced, gaps: gaps, to: Double(top), within: 1.5)
            guard rough.count >= 3 else { break }
            let centre = median(rough)
            let members = nearestGaps(of: unplaced, gaps: gaps, to: centre, within: tolerance)
            guard members.count >= 3 else { break }
            let refined = median(members)
            distances.append(refined)
            unplaced.removeAll { j in (gaps[j] ?? []).contains { gap in abs(gap - refined) <= tolerance } }
            if unplaced.isEmpty { break }
        }
        guard !distances.isEmpty else { return nil }

        // Walk the song in order: a line stays with the distance the lines before it agreed on, and
        // moves to another only where it does not fit that one.
        func closeness(_ distance: Double, _ found: [Double]) -> Double {
            found.map { abs($0 - distance) }.min() ?? .infinity
        }
        var chosen: [Int: Int] = [:]
        var current: Int?
        for j in sung {
            guard let found = gaps[j] else { continue }
            if let c = current, closeness(distances[c], found) <= tolerance {
                chosen[j] = c
                continue
            }
            var best: (index: Int, gap: Double)?
            for (index, distance) in distances.enumerated() {
                let gap = closeness(distance, found)
                if gap <= tolerance, best == nil || gap < best!.gap { best = (index, gap) }
            }
            if let best {
                chosen[j] = best.index
                current = best.index
            }
        }

        // Most lines on either side must have been placed, and the lines of a group must agree.
        let placed = chosen.count
        guard placed >= 4,
              Double(placed) >= 0.7 * Double(min(anchors.count, sung.count)),
              Double(placed) >= 0.5 * Double(sung.count) else { return nil }
        var exact: [Int: [Double]] = [:]
        for (j, group) in chosen {
            guard let found = gaps[j] else { continue }
            let distance = distances[group]
            if let near = found.min(by: { abs($0 - distance) < abs($1 - distance) }) { exact[group, default: []].append(near) }
        }
        var offsets: [Int: Double] = [:]
        var strays: [Double] = []
        for (group, list) in exact where list.count >= 2 || group == 0 {
            let centre = median(list)
            offsets[group] = centre
            strays += list.map { abs($0 - centre) }
        }
        guard !offsets.isEmpty, !strays.isEmpty, median(strays) <= 0.6 else { return nil }

        // Every row moves by the distance of the line before it that was placed (or the first that was).
        var moves: [Int: Double] = [:]
        var carried: Double?
        for j in timed.indices {
            if let group = chosen[j], let offset = offsets[group] { carried = offset }
            if let carried { moves[j] = carried }
        }
        if let first = timed.indices.compactMap({ moves[$0] }).first {
            for j in timed.indices where moves[j] == nil { moves[j] = first }
        }

        var out = rows
        var last = 0.0
        for j in timed.indices {
            guard let move = moves[j], let moved = shifted(rows[timed[j].row], by: move) else { return nil }
            out[timed[j].row] = moved
            last = max(last, timed[j].time + move)
        }
        if let length = base.duration, length > 0, last > length + 15 { return nil }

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

    // MARK: Pieces

    /// Two copies often split a long line differently, so one line being the start of (or inside)
    /// the other counts, when it is long enough to mean something.
    static func same(_ x: String, _ y: String) -> Bool {
        if x == y { return true }
        return min(x.count, y.count) >= 6 && (x.contains(y) || y.contains(x))
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// For each line, the distance closest to `target`, kept when it is within `within` seconds of it.
    private static func nearestGaps(of lines: [Int], gaps: [Int: [Double]], to target: Double, within: Double) -> [Double] {
        var out: [Double] = []
        for j in lines {
            guard let found = gaps[j], let near = found.min(by: { abs($0 - target) < abs($1 - target) }) else { continue }
            if abs(near - target) <= within { out.append(near) }
        }
        return out
    }

    private static let leading = try! NSRegularExpression(pattern: #"^\s*\[(\d{1,3}):(\d{1,2}(?:\.\d{1,3})?)\]"#)
    private static let tags = try! NSRegularExpression(pattern: #"([\[<])(\d{1,3}):(\d{1,2}(?:\.\d{1,3})?)([\]>])"#)
    private static let anyTag = try! NSRegularExpression(pattern: #"\[[^\]]*\]|<[^>]*>"#)

    /// When a row of LRC text starts, or nil for a row that is not a timed line.
    static func leadingTime(of row: String) -> Double? {
        let ns = row as NSString
        guard let match = leading.firstMatch(in: row, range: NSRange(location: 0, length: ns.length)),
              let minutes = Double(ns.substring(with: match.range(at: 1))),
              let seconds = Double(ns.substring(with: match.range(at: 2))) else { return nil }
        return minutes * 60 + seconds
    }

    /// The words of a row with every `[mm:ss.xx]` and `<mm:ss.xx>` tag taken out.
    static func stripTags(_ row: String) -> String {
        let ns = row as NSString
        return anyTag.stringByReplacingMatches(in: row, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            .trimmingCharacters(in: .whitespaces)
    }

    /// A row with every time tag moved by `offset` seconds, or nil when a time would come before the start.
    static func shifted(_ row: String, by offset: Double) -> String? {
        let ns = row as NSString
        var out = row
        let matches = tags.matches(in: row, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            guard let minutes = Double(ns.substring(with: match.range(at: 2))),
                  let seconds = Double(ns.substring(with: match.range(at: 3))) else { return nil }
            let moved = minutes * 60 + seconds + offset
            guard moved > -0.005 else { return nil }
            let hundredths = max(0, Int((moved * 100).rounded()))
            let text = ns.substring(with: match.range(at: 1))
                + String(format: "%02d:%05.2f", hundredths / 6000, Double(hundredths % 6000) / 100)
                + ns.substring(with: match.range(at: 4))
            guard let range = Range(match.range, in: out) else { return nil }
            out.replaceSubrange(range, with: text)
        }
        return out
    }
}

public extension WordTimingUpgrade {
    /// As `upgraded(_:with:)`, and when the two copies are timed against different cuts of the song,
    /// with `candidate` moved onto the timing of `base` (`WordRetiming`). Only where `allowShift`.
    static func upgraded(_ base: LRCLIBRecord, with candidate: LRCLIBRecord, allowShift: Bool) -> LRCLIBRecord? {
        if let same = upgraded(base, with: candidate) { return same }
        guard allowShift else { return nil }
        return WordRetiming.retimed(base, with: candidate)
    }
}

extension WordRetiming {
    /// The lengths, other than `length`, at which the song is on the lyrics database: the studio
    /// recording is usually the one with the most timed copies. At most two, the most copies first.
    /// A length far from the video's (a mix, a medley) is not offered.
    public static func studioLengths(in records: [LRCLIBRecord], besides length: TimeInterval) -> [TimeInterval] {
        var seenIDs = Set<Int>()
        var lengths: [Double] = []
        for record in records where record.hasSynced && seenIDs.insert(record.id).inserted {
            guard let d = record.duration, d >= 30, length <= 0 || (d >= length * 0.5 && d <= length * 1.5) else { continue }
            lengths.append(d)
        }
        var groups: [[Double]] = []
        for d in lengths.sorted() {
            if let last = groups.last?.last, d - last <= 2 { groups[groups.count - 1].append(d) } else { groups.append([d]) }
        }
        let others = groups.filter { abs(median($0) - length) > 3 }
        let ranked = others.sorted { a, b in
            a.count != b.count ? a.count > b.count : abs(median(a) - length) < abs(median(b) - length)
        }
        return ranked.prefix(2).map { median($0).rounded() }
    }
}

public extension LyricsProvider {
    /// A word-timed copy of the song, moved onto the timing of `base` (lines timed against the video
    /// that is playing). The word-timed sources only know the studio recording, so they are asked
    /// about it by its own length, and what they give is used only where `WordRetiming` finds the
    /// same lines at a steady distance. `seen`, the copies found on the lyrics database, say which
    /// lengths the song has; without them one more search finds out. `alsoAsPlaying` asks the sources
    /// about the length of the video itself first (for lyrics that were not looked up with them).
    func shiftedWordCopy(
        for base: LRCLIBRecord,
        query: TrackQuery,
        seen: [LRCLIBRecord]? = nil,
        sources: [any FallbackLyricsSource],
        alsoAsPlaying: Bool = false
    ) async -> (record: LRCLIBRecord?, trace: [String]) {
        guard !sources.isEmpty, base.hasSynced, !WordTimingUpgrade.hasWords(base) else { return (nil, []) }
        var records = seen ?? []
        if seen == nil {
            var asked = Set<String>()
            for q in [query, query.cleaned()] where asked.insert("\(q.title)|\(q.artist)").inserted {
                if Task.isCancelled { return (nil, []) }
                if let found = try? await client.search(title: q.title, artist: q.artist, query: nil) { records += found }
            }
        }
        // `alsoAsPlaying`: the sources have not been asked about the length of the video itself yet.
        let lengths = (alsoAsPlaying && query.duration > 0 ? [query.duration.rounded()] : [])
            + WordRetiming.studioLengths(in: records, besides: query.duration)
        guard !lengths.isEmpty else { return (nil, ["no other length of this song is known, so a word-timed copy cannot be lined up with it"]) }

        var trace: [String] = []
        for length in lengths {
            for source in sources {
                if Task.isCancelled { return (nil, trace) }
                var studio = query
                studio.duration = length
                guard let other = await source.find(studio) else {
                    trace.append("\(source.name): nothing at \(Int(length)) s")
                    continue
                }
                if let moved = WordRetiming.retimed(base, with: other) {
                    trace.append("\(source.name): word-timed lyrics for the \(Int(length)) s recording, lined up with these lyrics; using them")
                    return (moved, trace)
                }
                trace.append("\(source.name): a copy for the \(Int(length)) s recording, but it does not line up with these lyrics")
            }
        }
        return (nil, trace)
    }
}
