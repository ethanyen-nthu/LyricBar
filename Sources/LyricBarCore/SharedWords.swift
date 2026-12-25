// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// A television clip or a cover whose title names the song and not who made it ("The whole hall in tears singing 《Song》").
/// Many songs can share a name, so the name does not say which one it is. The copies do: when most of the timed
/// copies filed under that name have the same words, whoever is listed as the singer, it is a song people sing, and those are
/// its words.
public enum SharedWords {
    static let minimumCopies = 4
    static let minimumShare = 0.6

    /// The usual copy of the song named in the video's title, or nil when the copies of that name are of different songs or few.
    public static func pick(among records: [LRCLIBRecord], for video: YouTubeTitle.VideoText, duration: TimeInterval) -> LRCLIBRecord? {
        var seen = Set<Int>()
        let copies = records.filter {
            seen.insert($0.id).inserted && YouTubeTitle.isNamedPerformance($0, in: video, duration: duration)
        }
        guard copies.count >= minimumCopies else { return nil }
        let words = copies.map(lines)
        var group: [Int] = []
        for i in copies.indices where words[i].count >= 6 {
            let same = copies.indices.filter { alike(words[i], words[$0]) }
            if same.count > group.count { group = same }
        }
        guard group.count >= minimumCopies, Double(group.count) >= minimumShare * Double(copies.count) else { return nil }
        // Of those, the timing most of them share, and then the length nearest the video's.
        let usual = group.map { copies[$0] }
        func rank(_ record: LRCLIBRecord) -> (Int, Double) {
            (-StudioTiming.cluster(of: record, among: usual).count, abs((record.duration ?? 0) - duration))
        }
        return usual.min { rank($0) < rank($1) }
    }

    private static func lines(_ record: LRCLIBRecord) -> Set<String> {
        Set(LRC.parse(record.syncedLyrics ?? "").map { YouTubeTitle.key($0.text) }.filter { $0.count >= 4 })
    }

    /// Most of the shorter copy's lines are in the other one too.
    private static func alike(_ a: Set<String>, _ b: Set<String>) -> Bool {
        let fewer = min(a.count, b.count)
        return fewer >= 6 && Double(a.intersection(b).count) >= 0.6 * Double(fewer)
    }
}
