// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Chooses between several uploaded copies of the same song's timed lyrics.
///
/// LRCLIB often holds a dozen copies of one song, and for some songs they do not agree: a
/// few were timed against a different cut and start seconds earlier or later than the rest.
/// The length each copy lists is no guide (identical lyrics are filed under lengths that are
/// minutes apart), so the first copy found can be one of the odd ones. When most of the other
/// copies agree with each other and the first pick does not, take one of the majority's.
public enum LyricsConsensus {
    /// Copies whose lines are this close, on the whole, count as the same timing.
    public static let agreeWithin: TimeInterval = 0.75
    /// A copy this far from the majority is clearly timed differently, not just rounded differently.
    public static let clearlyDifferent: TimeInterval = 1.5
    /// Fewer lines in common than this say nothing about whether two copies agree.
    static let minimumCommonLines = 6
    /// When a big majority agrees (at least `overwhelmingCopies` of them, and four times as many as those
    /// outside it), a copy that is only this far from them, or more, gives way: a second is already
    /// noticeable, and a dozen copies filed under one timing are not a coincidence.
    public static let overwhelmingSeparation: TimeInterval = 0.8
    static let overwhelmingCopies = 6

    public struct Pick {
        public var record: LRCLIBRecord
        /// What was found, for the lookup trace; nil when there was nothing to compare.
        public var note: String?
    }

    /// `preferred`, unless it is the odd one out among the copies in `results` that are the same
    /// song at about the same length; then the majority's copy whose length is closest.
    public static func pick(preferred: LRCLIBRecord, among results: [LRCLIBRecord], for q: TrackQuery) -> Pick {
        let wantTitle = ChineseScript.matchKey(q.title)
        let wantArtist = ChineseScript.matchKey(q.artist)
        guard !wantTitle.isEmpty else { return Pick(record: preferred, note: nil) }
        let allowance = max(4, min(10, q.duration * 0.04))

        var copies: [(record: LRCLIBRecord, times: [String: [TimeInterval]])] = []
        var seen = Set<Int>()
        for record in [preferred] + results where record.hasSynced && seen.insert(record.id).inserted {
            if record.id != preferred.id {
                guard ChineseScript.matchKey(record.trackName ?? "") == wantTitle else { continue }
                if !wantArtist.isEmpty {
                    let have = ChineseScript.matchKey(record.artistName ?? "")
                    guard !have.isEmpty, have.contains(wantArtist) || wantArtist.contains(have) else { continue }
                }
                if q.duration > 0 {
                    guard let length = record.duration, abs(length - q.duration) <= allowance else { continue }
                }
            }
            let lines = LRC.parse(record.syncedLyrics ?? "")
            guard lines.count >= minimumCommonLines else { continue }
            copies.append((record, table(lines)))
        }
        guard copies.count >= 4, let mine = copies.firstIndex(where: { $0.record.id == preferred.id }) else {
            return Pick(record: preferred, note: nil)
        }

        let n = copies.count
        func shift(_ a: Int, _ b: Int) -> TimeInterval? { median(copies[a].times, against: copies[b].times) }
        func gap(_ i: Int) -> Double {
            guard q.duration > 0, let length = copies[i].record.duration else { return 0 }
            return abs(length - q.duration)
        }

        // The copy most others agree with.
        var agreeing = [Int](repeating: 0, count: n)
        for a in 0..<n {
            for b in 0..<n where a != b {
                if let s = shift(a, b), abs(s) <= agreeWithin { agreeing[a] += 1 }
            }
        }
        guard let centre = (0..<n).max(by: { a, b in
            agreeing[a] != agreeing[b] ? agreeing[a] < agreeing[b] : gap(a) > gap(b)
        }) else { return Pick(record: preferred, note: nil) }

        let others = (0..<n).filter { $0 != centre }
        let comparable = others.filter { shift($0, centre) != nil }
        let cluster = [centre] + comparable.filter { abs(shift($0, centre) ?? .infinity) <= agreeWithin }
        let compared = "compared with \(n - 1) other cop\(n == 2 ? "y" : "ies")"

        if cluster.contains(mine) {
            return Pick(record: preferred, note: "\(compared): #\(preferred.id) is in the majority on timing")
        }
        let outside = comparable.count - (cluster.count - 1)
        let overwhelming = cluster.count >= overwhelmingCopies && cluster.count >= 4 * max(outside, 1)
        guard let off = shift(mine, centre), abs(off) >= (overwhelming ? overwhelmingSeparation : clearlyDifferent) else {
            return Pick(record: preferred, note: "\(compared): #\(preferred.id) could not be told apart from the rest")
        }
        guard cluster.count >= 3, cluster.count > 2 * outside else {
            return Pick(record: preferred, note: "\(compared): no clear majority, keeping #\(preferred.id)")
        }

        let chosen = cluster.min(by: { a, b in
            if gap(a) != gap(b) { return gap(a) < gap(b) }
            if copies[a].record.lyricsRank != copies[b].record.lyricsRank { return copies[a].record.lyricsRank < copies[b].record.lyricsRank }
            return copies[a].record.id < copies[b].record.id
        }) ?? centre
        let note = String(
            format: "%@: %d of %d agree on timing but #%d runs %.1f s %@ than them; using #%d",
            compared, cluster.count, comparable.count + 1, preferred.id, abs(off), off < 0 ? "earlier" : "later", copies[chosen].record.id
        )
        return Pick(record: copies[chosen].record, note: note)
    }

    /// The times each distinct line (ignoring punctuation and Chinese script) is sung at, in order.
    private static func table(_ lines: [LyricLine]) -> [String: [TimeInterval]] {
        var out: [String: [TimeInterval]] = [:]
        for line in lines {
            let key = ChineseScript.matchKey(line.text)
            if !key.isEmpty { out[key, default: []].append(line.time) }
        }
        return out
    }

    /// How much later `a`'s lines are than `b`'s: the median over the lines both have, repeats
    /// paired in order. Nil when too few lines are in common to say.
    private static func median(_ a: [String: [TimeInterval]], against b: [String: [TimeInterval]]) -> TimeInterval? {
        var deltas: [TimeInterval] = []
        for (key, times) in a {
            guard let other = b[key] else { continue }
            for (x, y) in zip(times, other) { deltas.append(x - y) }
        }
        guard deltas.count >= minimumCommonLines else { return nil }
        deltas.sort()
        let middle = deltas.count / 2
        return deltas.count % 2 == 1 ? deltas[middle] : (deltas[middle - 1] + deltas[middle]) / 2
    }
}
