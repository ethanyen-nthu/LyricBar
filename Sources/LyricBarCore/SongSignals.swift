// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// One song YouTube lists under a video's description ("Music, 10 songs"), with its singer.
public struct ShelfSong: Equatable, Sendable {
    public var title: String
    public var artist: String

    public init(title: String, artist: String) {
        self.title = title
        self.artist = artist
    }

    /// How the list readers take it: "Artist - Song", or the song alone.
    public var line: String { artist.isEmpty ? title : "\(artist) - \(title)" }
}

/// Whether a YouTube video is music at all, from what the page says about it: the music YouTube
/// lists under the description, the hashtags, the category, the title. A podcast, a lecture or a
/// vlog says none of that, and looking up lyrics for it only finds the wrong song.
public enum SongSignals {
    public enum Verdict: Equatable, Sendable {
        /// Music, and what says so.
        case song(String)
        /// Nothing says music, and what was looked at.
        case notSong(String)
        /// The page said too little to tell.
        case unknown
    }

    /// `shelfKnown` is true when the page's description data was read for this video, so that an empty
    /// `shelf` means no music is listed and not that nothing was read yet.
    public static func judge(
        category: String?,
        shelf: [ShelfSong],
        shelfKnown: Bool,
        hashtags: [String],
        title: String,
        channel: String,
        listsSongs: Bool
    ) -> Verdict {
        if !shelf.isEmpty { return .song("YouTube lists \(shelf.count) songs under the description") }
        if listsSongs { return .song("the description lists songs") }
        if let category, category.caseInsensitiveCompare("Music") == .orderedSame { return .song("category Music") }
        if let tag = hashtags.first(where: { musicTag($0) }) { return .song("hashtag \(tag)") }
        if let cue = titleCue(title: title, channel: channel) { return .song(cue) }
        // Without the page's description data, a missing shelf says nothing.
        guard shelfKnown else { return .unknown }
        let known = (category ?? "").isEmpty ? "no category" : "category \(category ?? "")"
        return .notSong("no music listed under the description, no music hashtags, \(known)")
    }

    private static let musicTags: Set<String> = [
        "music", "song", "songs", "lyrics", "lyric", "lyricvideo", "lyricsvideo", "mv", "musicvideo", "officialmv",
        "officialvideo", "officialaudio", "officialmusicvideo", "audio", "playlist", "cover", "remix", "kpop", "jpop",
        "cpop", "pop", "rock", "rnb", "hiphop", "rap", "edm", "lofi", "jazz", "ost", "acoustic", "instrumental",
        "karaoke", "newmusic", "bestsongs", "歌詞", "歌词", "歌曲", "歌", "音樂", "音乐", "音楽", "가사", "노래", "음악",
        "플레이리스트", "플리", "歌詞付き", "歌ってみた", "カバー", "翻唱",
    ]

    private static func musicTag(_ tag: String) -> Bool {
        let key = String(tag.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || ($0.value >= 0x2E80) }.map(Character.init))
        return musicTags.contains(key)
    }

    private static let titleWords = [
        "lyrics", "lyric video", "official video", "official audio", "official music video", "music video", "(mv)", "[mv]",
        " mv ", "m/v", "visualizer", "remix", "cover", "karaoke", "playlist", "(audio)", "[audio]", "full album", "feat.", " ft.",
        "歌詞", "歌词", "가사", "플레이리스트", "플리", "노래", "音樂", "音乐", "動態歌詞", "歌ってみた", "【mv】", "mv】",
    ]

    /// A title that reads like a song's: a word music uploads use, a channel that is an artist's topic or Vevo, or "Artist - Song".
    private static func titleCue(title: String, channel: String) -> String? {
        let lowered = " " + title.lowercased() + " "
        if let word = titleWords.first(where: { lowered.contains($0) }) { return "the title says \"\(word.trimmingCharacters(in: .whitespaces))\"" }
        let channelLowered = channel.lowercased()
        if channelLowered.hasSuffix("- topic") || channelLowered.hasSuffix("vevo") || channelLowered.contains("official artist channel") {
            return "the channel is an artist's"
        }
        for separator in [" - ", " – ", " — "] {
            let parts = title.components(separatedBy: separator)
            if parts.count == 2, parts.allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0.split(separator: " ").count <= 7 }) {
                return "the title reads \"Artist - Song\""
            }
        }
        return nil
    }
}
