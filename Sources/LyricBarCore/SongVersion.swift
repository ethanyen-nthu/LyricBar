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

    /// What is shown for an instrumental recording: no lyrics, and the page says so.
    public static func instrumentalRecord(for query: TrackQuery) -> LRCLIBRecord {
        LRCLIBRecord(id: 0, trackName: query.title, artistName: query.artist, albumName: query.album,
                     duration: query.duration > 0 ? query.duration : nil, instrumental: true)
    }
}
