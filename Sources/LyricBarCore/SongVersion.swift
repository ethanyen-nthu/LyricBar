// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// What a title says about which recording of a song it is, where that changes whose lyrics belong to it.
public enum SongVersion {
    /// True when the title says the recording has no vocals ("(Instrumental)", "Off Vocal", 伴奏). An
    /// instrumental is as long as the song, so a length check lets the song's sung lyrics through.
    public static func isInstrumental(_ title: String) -> Bool {
        let lower = title.lowercased()
        let cjk = ["伴奏", "纯音乐", "純音樂", "无人声", "無人聲", "オフボーカル", "オフヴォーカル", "インスト", "반주", "인스트"]
        if cjk.contains(where: { lower.contains($0) }) { return true }
        let words = lower.split(whereSeparator: { !$0.isLetter }).map(String.init)
        if words.contains("instrumental") || words.contains("inst") { return true }
        for index in words.indices.dropLast() where words[index] == "off" && (words[index + 1] == "vocal" || words[index + 1] == "vocals") { return true }
        return words.contains("offvocal")
    }

    /// True when a lyrics record is itself the instrumental recording: flagged so, or named so.
    public static func isInstrumental(_ record: LRCLIBRecord) -> Bool {
        record.instrumental == true || isInstrumental(record.trackName ?? "")
    }

    /// Settles what an instrumental recording shows: a copy of the lyrics that is itself the instrumental or off-vocal
    /// recording (LRCLIB holds many, timed to the karaoke track) if one is as long as it, else no lyrics and a page
    /// that says so. The song's sung lyrics are never used for it. Does nothing when `result` already holds such a copy.
    public static func settle(_ result: inout LookupResult, for query: TrackQuery) {
        if let found = result.record, isInstrumental(found) { return }
        let base = baseKey(query.title)
        let own = result.candidates
            .filter { copy in
                guard isInstrumental(copy), copy.hasContent, baseKey(copy.trackName ?? "") == base else { return false }
                guard query.duration > 0 else { return true }
                return copy.duration.map { abs($0 - query.duration) <= 4 } ?? false
            }
            .min { rank($0, query.duration) < rank($1, query.duration) }
        if let own {
            result.trace.append("  the title says it is instrumental: using #\(own.id), which is the instrumental recording")
            result.record = own
        } else if let found = result.record {
            result.trace.append("  the title says it is instrumental, and #\(found.id) has sung lyrics: not using it")
            result.record = instrumentalRecord(for: query)
        } else {
            result.trace.append("  the title says it is instrumental")
            result.record = instrumentalRecord(for: query)
        }
        result.failure = nil
        result.studioOnly = false
        result.speed = nil
        result.timingBase = nil
    }

    private static func rank(_ copy: LRCLIBRecord, _ length: Double) -> Double {
        (copy.hasSynced ? 0 : 10) + (copy.duration.map { abs($0 - length) } ?? 5)
    }

    /// The song's name without brackets, a " - Instrumental" tail or the Chinese script it is written in.
    private static func baseKey(_ title: String) -> String {
        ChineseScript.matchKey(title.replacingOccurrences(of: "\\s+-\\s+.*$", with: "", options: .regularExpression))
    }

    /// What is shown for an instrumental recording: no lyrics, and the page says so.
    public static func instrumentalRecord(for query: TrackQuery) -> LRCLIBRecord {
        LRCLIBRecord(id: 0, trackName: query.title, artistName: query.artist, albumName: query.album,
                     duration: query.duration > 0 ? query.duration : nil, instrumental: true)
    }
}
