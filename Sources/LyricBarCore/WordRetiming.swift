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

        // For each sung line of the candidate, every distance at which the base says the same line. A base
        // line often holds two or three of the candidate's lines (copies split long lines differently), so
        // the line is also read together with the ones after it; only the start of a base line counts as
        // the same place (the second half of a merged line starts later than the base line does).
        var gaps: [Int: [Double]] = [:]
        var spans: [Int: [(gap: Double, count: Int)]] = [:]
        for j in sung {
            var joined = ""
            for count in 1...3 {
                let end = j + count - 1
                guard end < timed.count, count == 1 || !timed[end].key.isEmpty else { break }
                joined += timed[end].key
                // Together with the lines after it, it has to be what one base line says (which may go on).
                for anchor in anchors where count == 1 ? same(joined, anchor.key) : anchor.key.hasPrefix(joined) {
                    let gap = anchor.time - timed[j].time
                    guard range.contains(gap) else { continue }
                    spans[j, default: []].append((gap, count))
                    if !(gaps[j] ?? []).contains(where: { abs($0 - gap) < 0.001 }) { gaps[j, default: []].append(gap) }
                }
            }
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
        // moves to another only where it does not fit that one and the other keeps it after the line above
        // (a video never plays two lines in the wrong order). The lines one base line holds together
        // go with the first of them.
        func closeness(_ distance: Double, _ found: [Double]) -> Double {
            found.map { abs($0 - distance) }.min() ?? .infinity
        }
        var chosen: [Int: Int] = [:]
        var current: Int?
        var coverLeft = 0
        var previousEnd: Double?
        for j in sung {
            if coverLeft > 0, let c = current {
                chosen[j] = c
                coverLeft -= 1
                previousEnd = timed[j].time + distances[c]
                continue
            }
            guard let found = gaps[j] else { continue }
            var picked: Int?
            if let c = current, closeness(distances[c], found) <= tolerance {
                picked = c
            } else {
                var best: (index: Int, gap: Double)?
                for (index, distance) in distances.enumerated() {
                    let gap = closeness(distance, found)
                    guard gap <= tolerance else { continue }
                    if let previousEnd, timed[j].time + distance < previousEnd - 0.5 { continue }
                    if best == nil || gap < best!.gap { best = (index, gap) }
                }
                if let best {
                    picked = best.index
                    current = best.index
                }
            }
            guard let group = picked else { continue }
            chosen[j] = group
            previousEnd = timed[j].time + distances[group]
            let counts = (spans[j] ?? []).filter { abs($0.gap - distances[group]) <= tolerance }.map { $0.count }
            coverLeft = (counts.max() ?? 1) - 1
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
            if let near = found.min(by: { abs($0 - distance) < abs($1 - distance) }), abs(near - distance) <= tolerance {
                exact[group, default: []].append(near)
            }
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
        var before: (original: Double, moved: Double)?
        for j in timed.indices {
            guard let move = moves[j], let moved = shifted(rows[timed[j].row], by: move) else { return nil }
            // A move may not put a line before the one above it when the studio copy had them in order.
            if let before, timed[j].time >= before.original, timed[j].time + move < before.moved - 0.02 { return nil }
            before = (timed[j].time, timed[j].time + move)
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

    /// Two copies often split a long line differently, so one line being the start of the other counts,
    /// when it is long enough to mean something. (A line found in the middle of another does not: it
    /// starts later than that one does, so its time says nothing about the distance.)
    static func same(_ x: String, _ y: String) -> Bool {
        if x == y { return true }
        return min(x.count, y.count) >= 6 && (x.hasPrefix(y) || y.hasPrefix(x))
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

extension WordRetiming {
    /// Puts the word timing of `candidate` on the lines of `base` one line at a time, for when the two
    /// copies do not stand at a steady distance (another recording, another edit, lines timed by hand).
    ///
    /// Each line of `base` says where the line starts, and the same line of `candidate` says how its words
    /// are spread over it: the first word where the line starts, the rest after the same pauses, as the
    /// recording had them. The pauses are stretched only by how much longer or shorter the whole song runs
    /// in `base`, and no word goes past where the next line starts. A line that `candidate` does not have
    /// (or says differently) stays as it was, without word timing, and is lit up at an even pace.
    ///
    /// Lines that `candidate` splits in two or three are joined. Needs at least four lines, and half the
    /// lines of `base`, found in `candidate` in the same order.
    public static func followed(_ base: LRCLIBRecord, with candidate: LRCLIBRecord) -> LRCLIBRecord? {
        guard WordTimingUpgrade.hasWords(candidate), let text = candidate.syncedLyrics else { return nil }
        let rows = text.components(separatedBy: "\n")
        var timed: [(row: Int, time: Double, key: String)] = []
        for (index, raw) in rows.enumerated() {
            guard let time = leadingTime(of: raw) else { continue }
            let key = ChineseScript.matchKey(stripTags(raw))
            if !key.isEmpty { timed.append((index, time, key)) }
        }
        let lines = LRC.parse(base.syncedLyrics ?? "")
        let keys = lines.map { ChineseScript.matchKey($0.text) }
        let sung = lines.indices.filter { !keys[$0].isEmpty }
        guard sung.count >= 4, timed.count >= 4 else { return nil }

        // In song order, each line of the base with the rows of the candidate that say it.
        var matches: [Int: (first: Int, count: Int)] = [:]
        var next = 0
        for i in sung {
            var best: (first: Int, count: Int, score: Double)?
            for j in next..<min(timed.count, next + 12) {
                var joined = ""
                for count in 1...3 where j + count <= timed.count {
                    joined += timed[j + count - 1].key
                    let score = similarity(keys[i], joined)
                    if score >= 0.8, best == nil || score > best!.score + 0.001 { best = (j, count, score) }
                    if joined.count > keys[i].count * 2 { break }
                }
            }
            if let best {
                matches[i] = (best.first, best.count)
                next = best.first + best.count
            }
        }
        guard matches.count >= 4, Double(matches.count) >= 0.5 * Double(sung.count) else { return nil }

        // How much longer the base runs than the candidate over the song: the middle of its first quarter
        // against the middle of its last, so a line a second or two off does not matter. Near 1 means 1.
        let order = sung.compactMap { i in matches[i].map { (base: lines[i].time, cand: timed[$0.first].time) } }
        var tempo = 1.0
        if order.count >= 6 {
            let quarter = max(2, order.count / 4)
            let baseSpan = median(order.suffix(quarter).map { $0.base }) - median(order.prefix(quarter).map { $0.base })
            let candSpan = median(order.suffix(quarter).map { $0.cand }) - median(order.prefix(quarter).map { $0.cand })
            if candSpan >= 20, baseSpan > 0 { tempo = min(1.4, max(0.7, baseSpan / candSpan)) }
            if abs(tempo - 1) < 0.05 { tempo = 1 }
        }

        var out: [String] = []
        for (i, line) in lines.enumerated() {
            guard let match = matches[i] else {
                out.append("[\(stamp(line.time))]" + line.text)
                continue
            }
            var row = rows[timed[match.first].row]
            for k in 1..<max(1, match.count) {
                row += " " + rows[timed[match.first + k].row].replacingOccurrences(of: #"^\s*\[[^\]]*\]"#, with: "", options: .regularExpression)
            }
            let limit = i + 1 < lines.count ? lines[i + 1].time - 0.05 : .infinity
            guard let mapped = mapped(row, from: timed[match.first].time, to: line.time, tempo: tempo, limit: limit) else { return nil }
            out.append(mapped)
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

    /// How alike two lines are, 0 to 1: 1 for the same letters, and for longer lines the share of two-letter
    /// pieces they have in common, so "gonna" against "going to" still comes close.
    static func similarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let x = Array(a), y = Array(b)
        guard x.count >= 3, y.count >= 3 else { return 0 }
        var counts: [String: Int] = [:]
        for i in 0..<(x.count - 1) { counts[String([x[i], x[i + 1]]), default: 0] += 1 }
        var common = 0
        for i in 0..<(y.count - 1) {
            let piece = String([y[i], y[i + 1]])
            if let left = counts[piece], left > 0 {
                counts[piece] = left - 1
                common += 1
            }
        }
        return 2 * Double(common) / Double((x.count - 1) + (y.count - 1))
    }

    private static func stamp(_ time: Double) -> String {
        let hundredths = max(0, Int((time * 100).rounded()))
        return String(format: "%02d:%05.2f", hundredths / 6000, Double(hundredths % 6000) / 100)
    }

    /// A row with its line tag at `target` and every word tag the same distance after it as before
    /// (times `tempo`), none later than `limit`.
    private static func mapped(_ row: String, from start: Double, to target: Double, tempo: Double, limit: Double) -> String? {
        let ns = row as NSString
        var out = row
        for match in tags.matches(in: row, range: NSRange(location: 0, length: ns.length)).reversed() {
            guard let minutes = Double(ns.substring(with: match.range(at: 2))),
                  let seconds = Double(ns.substring(with: match.range(at: 3))) else { return nil }
            let open = ns.substring(with: match.range(at: 1))
            let time = open == "[" ? target : max(target, min(target + (minutes * 60 + seconds - start) * tempo, limit))
            let text = open + stamp(time) + ns.substring(with: match.range(at: 4))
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
        if let moved = WordRetiming.retimed(base, with: candidate) { return moved }
        // Lines split differently, or some of them missing: word by word. Then the same song written in Latin letters.
        if let woven = WordWeave.woven(base, with: candidate) { return woven }
        if let respelled = WordWeave.respelled(base, with: candidate) { return respelled }
        // Not at a steady distance: the words are still the song's, so they go on the lines one by one.
        return WordRetiming.followed(base, with: candidate)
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
    /// The lines of `base` with the time of every word, from the first source that has the song: asked by the name it is
    /// playing under, by the name its lyrics are filed under, by the names it has on Apple Music, and last by the other
    /// lengths the song is known to have.
    func wordTimedCopy(
        for base: LRCLIBRecord,
        query: TrackQuery,
        seen: [LRCLIBRecord]? = nil,
        sources: [any FallbackLyricsSource],
        names: (any SongNameSource)? = nil,
        isVideo: Bool
    ) async -> (record: LRCLIBRecord?, trace: [String]) {
        guard !sources.isEmpty, base.hasSynced, !WordTimingUpgrade.hasWords(base) else { return (nil, []) }
        var trace: [String] = []
        func ask(_ q: TrackQuery, _ note: String) async -> LRCLIBRecord? {
            for source in sources {
                if Task.isCancelled { return nil }
                guard let other = await source.find(q) else {
                    trace.append("\(source.name): nothing with word timing\(note)")
                    continue
                }
                if let better = WordTimingUpgrade.upgraded(base, with: other, allowShift: true) {
                    trace.append("\(source.name): a word-timed copy that agrees with these lyrics\(note), using it")
                    return better
                }
                trace.append("\(source.name): \(WordTimingUpgrade.hasWords(other) ? "a word-timed copy, but it does not agree with these lyrics" : "a copy without word timing")\(note)")
            }
            return nil
        }
        if let found = await ask(query, "") { return (found, trace) }
        var others: [TrackQuery] = []
        if let named = Self.queryNamedBy(base, like: query) { others.append(named) }
        // Only a name in another script gains from Apple's: the sources already know the others.
        if let names, (query.title + query.artist).unicodeScalars.contains(where: { LineProgress.isWide($0) }) {
            others += await names.names(for: query, isVideo: isVideo)
        }
        var asked = [query]
        for other in others.prefix(3) where !asked.contains(other) {
            asked.append(other)
            if let found = await ask(other, " as \"\(other.title)\" by \"\(other.artist)\"") { return (found, trace) }
        }
        // A video is the studio recording behind an intro, and an album or a single version is the same singing cut
        // differently, so the copy for the song's usual length is put on these lines.
        let moved = await shiftedWordCopy(for: base, query: query, seen: seen, sources: sources)
        return (moved.record, trace + moved.trace)
    }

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
                if let found = try? await client.search(title: q.title, artist: q.artist, query: nil) { records += found.withoutOverruns }
            }
        }
        // `alsoAsPlaying`: the sources have not been asked about the length of the video itself yet.
        let lengths = (alsoAsPlaying && query.duration > 0 ? [query.duration.rounded()] : [])
            + WordRetiming.studioLengths(in: records, besides: query.duration)
        guard !lengths.isEmpty else { return (nil, ["no other length of this song is known, so a word-timed copy cannot be lined up with it"]) }

        var trace: [String] = []
        // A video named by what its title says (or by nothing like the song) is also asked about by the lyrics copy's own
        // name for the song, which is the one the word-timed sources hold it under.
        let named = Self.queryNamedBy(base, like: query)
        for length in lengths {
            for source in sources {
                if Task.isCancelled { return (nil, trace) }
                var studio = query
                studio.duration = length
                var found = await source.find(studio)
                if found == nil, var again = named {
                    again.duration = length
                    found = await source.find(again)
                }
                guard let other = found else {
                    trace.append("\(source.name): nothing at \(Int(length)) s")
                    continue
                }
                if let moved = WordRetiming.retimed(base, with: other) {
                    trace.append("\(source.name): word-timed lyrics for the \(Int(length)) s recording, lined up with these lyrics; using them")
                    return (moved, trace)
                }
                if let followed = WordWeave.woven(base, with: other) ?? WordRetiming.followed(base, with: other) {
                    trace.append("\(source.name): word-timed lyrics for the \(Int(length)) s recording, put on these lyrics line by line; using them")
                    return (followed, trace)
                }
                trace.append("\(source.name): a copy for the \(Int(length)) s recording, but it does not line up with these lyrics")
            }
        }
        return (nil, trace)
    }

    /// The song as the lyrics copy itself names it ("盗墓笔记·十年人间" by "李常超", the bracketed alias "（Lao乾妈）" left off), when that
    /// is not what `query` already asks for. Nil when the copy has no names or they say the same.
    static func queryNamedBy(_ record: LRCLIBRecord, like query: TrackQuery) -> TrackQuery? {
        guard let title = record.trackName?.trimmingCharacters(in: .whitespaces), !title.isEmpty else { return nil }
        var artist = record.artistName ?? ""
        for open in ["(", "（", "[", "【"] {
            if let range = artist.range(of: open) { artist = String(artist[..<range.lowerBound]) }
        }
        artist = artist.trimmingCharacters(in: .whitespaces)
        let same = YouTubeTitle.key(title) == YouTubeTitle.key(query.title) && YouTubeTitle.key(artist) == YouTubeTitle.key(query.artist)
        guard !same else { return nil }
        return TrackQuery(title: title, artist: artist.isEmpty ? query.artist : artist, album: record.albumName ?? query.album, duration: query.duration)
    }
}
