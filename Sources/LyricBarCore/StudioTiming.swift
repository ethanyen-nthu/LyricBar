// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Timed lyrics follow one recording, and the recording in a video is often not the one the lyrics
/// database has: a music video starts with a scene, a live clip with a speech. The words are the same,
/// only the clock differs. This works out which recording a copy follows (the copies that agree on when
/// the first and the last line are sung are timed the same way, whatever length their label says) and how
/// much longer the video is than that recording.
public enum StudioTiming {
    /// What is known about a video next to the recording its lyrics are timed to.
    public struct Estimate: Equatable, Sendable {
        /// The length most of the copies timed this way are labelled with.
        public var studioLength: Double
        /// How much longer the video is than that recording, in seconds.
        public var extra: Double
        /// How many copies agree on that length.
        public var copies: Int

        public init(studioLength: Double, extra: Double, copies: Int) {
            self.studioLength = studioLength
            self.extra = extra
            self.copies = copies
        }
    }

    /// Less than this is not worth moving the lyrics for: it is the length of an ordinary lead-in.
    public static let minimumExtra: Double = 10

    /// When the first and the last sung line of a copy are.
    static func span(of record: LRCLIBRecord) -> (first: Double, last: Double)? {
        guard let synced = record.syncedLyrics else { return nil }
        let times = LRC.parse(synced)
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .map(\.time)
        guard let first = times.first, let last = times.last, last > first else { return nil }
        return (first, last)
    }

    /// `chosen` and the copies of the same song that are timed the same way: the same track name, and either the
    /// first and the last line within `tolerance` seconds of its, or most of the lines they share at the times the
    /// chosen copy has them. The second way is for a copy whose credits ("作词 : …" at the start, a block of thanks
    /// at the end) were left off, or that was rebuilt from a word-timed source: its first and last lines are not the
    /// others', but its lines are where theirs are.
    public static func cluster(of chosen: LRCLIBRecord, among records: [LRCLIBRecord], tolerance: Double = 1.5) -> [LRCLIBRecord] {
        var seen = Set<Int>()
        var group: [LRCLIBRecord] = []
        if seen.insert(chosen.id).inserted { group.append(chosen) }
        guard let mine = span(of: chosen) else { return group }
        let name = YouTubeTitle.key(chosen.trackName ?? "")
        let mineLines = sungLines(of: chosen)
        for record in records where record.hasSynced && seen.insert(record.id).inserted {
            guard YouTubeTitle.key(record.trackName ?? "") == name else { continue }
            if let theirs = span(of: record), abs(theirs.first - mine.first) <= tolerance, abs(theirs.last - mine.last) <= tolerance {
                group.append(record)
            } else if sameLineTimes(mineLines, sungLines(of: record), tolerance: tolerance) {
                group.append(record)
            }
        }
        return group
    }

    /// Each line's text (as a key) and time.
    private static func sungLines(of record: LRCLIBRecord) -> [(key: String, time: Double)] {
        LRC.parse(record.syncedLyrics ?? "").compactMap { line in
            let key = YouTubeTitle.key(line.text)
            return key.count >= 4 ? (key, line.time) : nil
        }
    }

    /// Whether two copies have most of their shared lines at the same times (within `tolerance`): at least six lines
    /// in common, and four in five of them where the other copy has them.
    static func sameLineTimes(_ a: [(key: String, time: Double)], _ b: [(key: String, time: Double)], tolerance: Double) -> Bool {
        guard a.count >= 6, b.count >= 6 else { return false }
        var times: [String: [Double]] = [:]
        for line in b { times[line.key, default: []].append(line.time) }
        var shared = 0
        var agreeing = 0
        for line in a {
            guard let candidates = times[line.key], let nearest = candidates.min(by: { abs($0 - line.time) < abs($1 - line.time) }) else { continue }
            shared += 1
            if abs(nearest - line.time) <= tolerance { agreeing += 1 }
        }
        return shared >= 6 && Double(agreeing) >= 0.8 * Double(shared)
    }

    /// The length most of the copies timed like `chosen` agree on (between equal counts, the shorter one), and how
    /// many agree: the studio recording's length, whatever length the video's own copies were labelled with.
    static func studioLength(of chosen: LRCLIBRecord, among records: [LRCLIBRecord]) -> (length: Double, copies: Int)? {
        let lengths = cluster(of: chosen, among: records).compactMap(\.duration).filter { $0 >= 60 }.sorted()
        guard !lengths.isEmpty else { return nil }
        var bands: [[Double]] = []
        for length in lengths {
            if let last = bands.last?.last, length - last <= 2 { bands[bands.count - 1].append(length) } else { bands.append([length]) }
        }
        guard let band = bands.max(by: { $0.count != $1.count ? $0.count < $1.count : $0[0] > $1[0] }) else { return nil }
        return (median(band), band.count)
    }

    /// The studio recording behind `chosen`, and how much longer than it a video of `videoLength` is.
    /// Nil when the video is as long as the recording (so nothing to move), or when what the copies say
    /// is not clear enough: when the copy has been labelled with the video's own length, the other
    /// length has to have more copies behind it, and at least two.
    public static func estimate(chosen: LRCLIBRecord, among records: [LRCLIBRecord], videoLength: Double) -> Estimate? {
        guard videoLength > 0, chosen.hasSynced else { return nil }
        let lengths = cluster(of: chosen, among: records).compactMap(\.duration).filter { $0 >= 60 }.sorted()
        guard !lengths.isEmpty else { return nil }
        var bands: [[Double]] = []
        for length in lengths {
            if let last = bands.last?.last, length - last <= 2 { bands[bands.count - 1].append(length) } else { bands.append([length]) }
        }
        // The length most copies agree on; between equal counts, the shorter one (a video's length
        // gets written on copies timed to the studio recording, never the other way round).
        guard let band = bands.max(by: { $0.count != $1.count ? $0.count < $1.count : $0[0] > $1[0] }) else { return nil }
        let studio = median(band)
        let extra = videoLength - studio
        guard extra >= minimumExtra, extra <= min(120, 0.5 * studio) else { return nil }
        if let atVideo = bands.first(where: { abs(median($0) - videoLength) <= 4 }) {
            guard band.count >= 2, band.count > atVideo.count else { return nil }
        }
        // Moved by `extra`, the lines still have to end inside the video.
        if let lines = span(of: chosen), lines.last + extra > videoLength + 2 { return nil }
        return Estimate(studioLength: studio.rounded(), extra: extra.rounded(), copies: band.count)
    }

    /// Of the copies that could be the song in a video of this length by `YouTubeTitle.studioFit`, the one
    /// that most others agree with on timing: the studio recording's usual copy. Nil when none could be.
    public static func pick(among records: [LRCLIBRecord], for video: YouTubeTitle.VideoText, duration: TimeInterval) -> LRCLIBRecord? {
        var seen = Set<Int>()
        let fits = records.filter { $0.hasSynced && seen.insert($0.id).inserted && YouTubeTitle.studioFit($0, for: video, duration: duration) != nil }
        var best: (record: LRCLIBRecord, size: Int, score: Double)?
        for record in fits {
            let size = cluster(of: record, among: fits).count
            let score = YouTubeTitle.studioFit(record, for: video, duration: duration) ?? .infinity
            if let current = best, size < current.size || (size == current.size && score >= current.score) { continue }
            best = (record, size, score)
        }
        return best?.record
    }

    /// The same song by the same artist at quite another length, when nothing nearer exists: the copy most others are timed
    /// like, and then the nearest in length.
    public static func otherRecording(among records: [LRCLIBRecord], for query: TrackQuery) -> LRCLIBRecord? {
        let plain = query.cleaned()
        let title = ChineseScript.matchKey(plain.title), artist = ChineseScript.matchKey(plain.artist)
        guard query.duration >= 60, !title.isEmpty, artist.count >= 2 else { return nil }
        var seen = Set<Int>()
        let fits = records.filter { record in
            guard record.hasSynced, let length = record.duration, length >= 60, seen.insert(record.id).inserted else { return false }
            let named = TrackQuery(title: record.trackName ?? "", artist: record.artistName ?? "", album: "", duration: length).cleaned()
            let by = ChineseScript.matchKey(named.artist)
            return ChineseScript.matchKey(named.title) == title && by.count >= 2 && (by.contains(artist) || artist.contains(by))
                && length >= query.duration * 0.6 && length <= query.duration * 1.7
        }
        func rank(_ record: LRCLIBRecord) -> (Int, Double) {
            (-cluster(of: record, among: fits).count, abs((record.duration ?? 0) - query.duration))
        }
        return fits.min { rank($0) < rank($1) }
    }

    private static func median(_ sorted: [Double]) -> Double {
        sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }
}

public extension LyricsProvider {
    /// Like `StudioTiming.estimate`, for a copy that was found some other way (saved earlier, or picked by
    /// hand): `seen` are the copies already known, and without them the lyrics database is asked for the
    /// song's copies under the video's reading of the title and under the copy's own names.
    func studioEstimate(for record: LRCLIBRecord, query: TrackQuery, seen: [LRCLIBRecord]? = nil) async -> StudioTiming.Estimate? {
        var records = seen ?? []
        if seen == nil {
            var asked = Set<String>()
            let names = [(query.title, query.artist), (query.cleaned().title, query.cleaned().artist), (record.trackName ?? "", record.artistName ?? "")]
            for (title, artist) in names where !title.isEmpty && asked.insert("\(title)|\(artist)").inserted {
                if Task.isCancelled { return nil }
                if let found = try? await client.search(title: title, artist: artist.isEmpty ? nil : artist, query: nil) { records += found.withoutOverruns }
            }
        }
        return StudioTiming.estimate(chosen: record, among: records, videoLength: query.duration)
    }
}
