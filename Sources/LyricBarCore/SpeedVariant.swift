// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// A song played faster or slower than the recording ("Sped Up", "Slowed + Reverb", nightcore).
///
/// Such a version is the studio recording played at another speed, so every line comes at the studio's time
/// multiplied by one number: the length of the version over the length of the recording. That is not a shift
/// (what the lookup does for a music video with an intro), and moving the lines by the difference in length
/// puts them further and further from where they are sung. When the title says the speed was changed and
/// the studio recording's copy is known, its times are multiplied instead.
public enum SpeedVariant {
    public enum Claim: Equatable, Sendable {
        case faster
        case slower
    }

    /// What a title says about the speed of the recording, or nil when it says nothing (or says both).
    public static func claim(in title: String) -> Claim? {
        let lower = title.lowercased()
        let flat = lower.replacingOccurrences(of: "[^a-z0-9\u{3400}-\u{9FFF}.]+", with: " ", options: .regularExpression)
        let padded = " " + flat.trimmingCharacters(in: .whitespaces) + " "
        // Chinese words only as a word of their own or as "…版": "加速度" (acceleration) is a song's name, not a speed.
        let faster = ["sped up", "speed up", "speedup", "spedup", "nightcore", "night core", "加速版", "快速版", "加快版", "快放版",
                      " 加速 ", " 加快 ", " 快放 "]
        let slower = ["slowed", " 降速 ", " 慢速 ", " 慢放 ", " 放慢 ", " 減速 ", " 减速 ", "降速版", "慢速版", "慢放版", "減速版", "减速版"]
        var up = faster.contains { padded.contains($0) }
        var down = slower.contains { padded.contains($0) }
        // A title that is only those words ("Speed Up" the song) names nothing that was sped up.
        if up || down {
            let rest = (faster + slower).reduce(padded) { $0.replacingOccurrences(of: $1, with: " ") }
            if rest.filter({ $0.isLetter || $0.isNumber }).count < 2 { return nil }
        }
        // "x1.25", "1.25x", "0.8x": a number with a decimal point, so "2x platinum" and "x2" are left alone.
        if let factor = numeric(padded) {
            if factor > 1 { up = true } else if factor < 1 { down = true }
        }
        if up == down { return nil }
        return up ? .faster : .slower
    }

    private static let numberPattern = try! NSRegularExpression(pattern: #"(?:^|\s)(?:x\s?(\d\.\d{1,2})|(\d\.\d{1,2})\s?x)(?:\s|$)"#)

    private static func numeric(_ padded: String) -> Double? {
        let ns = padded as NSString
        guard let match = numberPattern.firstMatch(in: padded, range: NSRange(location: 0, length: ns.length)) else { return nil }
        for group in 1...2 where match.range(at: group).location != NSNotFound {
            if let value = Double(ns.substring(with: match.range(at: group))), value > 0.3, value < 3 { return value }
        }
        return nil
    }

    /// How much longer (more than 1) or shorter (less than 1) the version is than the recording it was made from,
    /// when that agrees with what the title says. Under 3 % is not a change of speed.
    public static func scaleFactor(claim: Claim, videoLength: Double, studioLength: Double) -> Double? {
        guard videoLength > 0, studioLength >= 60 else { return nil }
        let factor = videoLength / studioLength
        switch claim {
        case .faster: return factor >= 0.5 && factor <= 0.97 ? factor : nil
        case .slower: return factor >= 1.03 && factor <= 1.8 ? factor : nil
        }
    }

    public struct Resolved: Sendable {
        /// The studio recording's copy with its times multiplied, and the version's length as its length.
        public var record: LRCLIBRecord
        public var factor: Double
        public var studioLength: Double
        /// How many copies agree on the studio recording's timing.
        public var copies: Int

        /// For the lookup trace.
        public var note: String {
            let what = factor > 1 ? "slowed" : "sped up"
            return "  the title says it is \(what), and no copy is timed to it: using the studio recording's copy (\(Int(studioLength)) s, \(copies) cop\(copies == 1 ? "y" : "ies") agree) with its times multiplied by \(String(format: "%.3f", factor))"
        }
    }

    /// Of `records`, the copies that `isSong` accepts and that have timed lyrics, the studio recording's: the
    /// largest group of copies timed the same way, whose usual length is taken for the recording's length. Its
    /// times are multiplied by `videoLength` over that length. Nil when the lengths do not fit what the title
    /// claims, or when the lines would not end inside the version.
    public static func resolve(
        claim: Claim,
        among records: [LRCLIBRecord],
        videoLength: Double,
        isSong: (LRCLIBRecord) -> Bool
    ) -> Resolved? {
        var seen = Set<Int>()
        let copies = records.filter { $0.hasSynced && ($0.duration ?? 0) >= 60 && isSong($0) && seen.insert($0.id).inserted }
        guard !copies.isEmpty else { return nil }
        var best: (record: LRCLIBRecord, size: Int)?
        for record in copies {
            let size = StudioTiming.cluster(of: record, among: copies).count
            if let current = best, size < current.size || (size == current.size && record.id >= current.record.id) { continue }
            best = (record, size)
        }
        guard let chosen = best?.record,
              let studio = StudioTiming.studioLength(of: chosen, among: copies),
              let factor = scaleFactor(claim: claim, videoLength: videoLength, studioLength: studio.length),
              let span = StudioTiming.span(of: chosen) else { return nil }
        // A copy whose lines run well past its own length is not timed to a recording of that length.
        guard span.last <= studio.length + 8, span.last * factor <= videoLength + 2 else { return nil }
        guard let text = chosen.syncedLyrics, let scaled = scaled(text, by: factor) else { return nil }
        let record = LRCLIBRecord(
            id: chosen.id, trackName: chosen.trackName, artistName: chosen.artistName, albumName: chosen.albumName,
            duration: videoLength.rounded(), instrumental: false, plainLyrics: chosen.plainLyrics, syncedLyrics: scaled
        )
        return Resolved(record: record, factor: factor, studioLength: studio.length.rounded(), copies: studio.copies)
    }

    private static let tag = try! NSRegularExpression(pattern: #"([\[<])(\d{1,3}):(\d{1,2}(?:\.\d{1,3})?)([\]>])"#)

    /// LRC text with every `[mm:ss.xx]` and `<mm:ss.xx>` time multiplied by `factor`.
    public static func scaled(_ lrc: String, by factor: Double) -> String? {
        guard factor.isFinite, factor > 0.3, factor < 3 else { return nil }
        let ns = lrc as NSString
        var out = lrc
        for match in tag.matches(in: lrc, range: NSRange(location: 0, length: ns.length)).reversed() {
            guard let minutes = Double(ns.substring(with: match.range(at: 2))),
                  let seconds = Double(ns.substring(with: match.range(at: 3))),
                  let range = Range(match.range, in: out) else { return nil }
            let hundredths = max(0, Int(((minutes * 60 + seconds) * factor * 100).rounded()))
            out.replaceSubrange(range, with: ns.substring(with: match.range(at: 1))
                + String(format: "%02d:%05.2f", hundredths / 6000, Double(hundredths % 6000) / 100)
                + ns.substring(with: match.range(at: 4)))
        }
        return out
    }
}

public extension LyricsProvider {
    /// For a song whose title says it was sped up or slowed: the studio recording's copy, found by the title without
    /// the brackets and dash notes, scaled to this length. `seen` are the copies the lookup already found; when none
    /// of them is the song, the lyrics database is asked once for it by that plainer name.
    func speedVariant(for query: TrackQuery, seen: [LRCLIBRecord]) async -> SpeedVariant.Resolved? {
        guard query.duration > 0, let claim = SpeedVariant.claim(in: query.title) else { return nil }
        let base = query.cleaned()
        let wantTitle = ChineseScript.matchKey(base.title)
        let wantArtist = ChineseScript.matchKey(base.artist)
        guard !wantTitle.isEmpty else { return nil }
        let isSong: (LRCLIBRecord) -> Bool = { record in
            guard ChineseScript.matchKey(record.trackName ?? "") == wantTitle else { return false }
            guard !wantArtist.isEmpty else { return true }
            let have = ChineseScript.matchKey(record.artistName ?? "")
            return !have.isEmpty && (have.contains(wantArtist) || wantArtist.contains(have))
        }
        var records = seen
        if !records.contains(where: isSong), !Task.isCancelled,
           let found = (try? await client.search(title: base.title, artist: base.artist.isEmpty ? nil : base.artist, query: nil))?.withoutOverruns {
            records += found
        }
        return SpeedVariant.resolve(claim: claim, among: records, videoLength: query.duration, isSong: isSong)
    }
}
