// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The "Music" section of a YouTube video's description: for each song YouTube recognised in the video, its rows
/// of credits (Song, Artist, Album, Licenses), written in the language of the page. The page's script hands over
/// each row's label and text as they stand; this says which row is the song and which is its singer.
public enum MusicCredits {
    public struct Row: Equatable, Sendable {
        public var label: String
        public var value: String

        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    fileprivate static func folded(_ text: String) -> String {
        var out = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = out.last, last == ":" || last == "：" { out.removeLast() }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let songLabels: Set<String> = Set([
        "song", "songs", "track", "title", "歌曲", "歌名", "曲名", "曲", "楽曲", "노래", "곡", "canción", "chanson", "lied", "música",
        "canzone", "песня", "трек", "musique", "musik", "muziek", "şarkı", "lagu",
    ].map { MusicCredits.folded($0) })

    private static let artistLabels: Set<String> = Set([
        "artist", "artists", "艺术家", "藝人", "藝術家", "演出者", "演唱者", "歌手", "表演者", "アーティスト", "아티스트", "artista",
        "artiste", "künstler", "intérprete", "interprète", "исполнитель", "артист", "artiest", "sanatçı", "artis",
    ].map { MusicCredits.folded($0) })

    private static let albumLabels: Set<String> = Set([
        "album", "专辑", "專輯", "アルバム", "앨범", "álbum", "альбом",
    ].map { MusicCredits.folded($0) })

    private static let licenceWords = ["licen", "lizenz", "授权", "授權", "ライセンス", "라이선스", "лиценз", "writers", "composer", "作词", "作曲", "作詞"]

    /// The songs a list of lockups names, in order, with their singers. A row is found by its label in the
    /// languages YouTube writes the section in; when no row carries a label that says "song" (a language not
    /// known here), the first row is the song and the row after it the singer, as they are in every language,
    /// unless that row's label says it is something else.
    public static func songs(in lockups: [[Row]]) -> [ShelfSong] {
        var out: [ShelfSong] = []
        for lockup in lockups {
            let shown = lockup.map { Row(label: folded($0.label), value: $0.value.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .filter { !$0.value.isEmpty }
            var songName = shown.first(where: { songLabels.contains($0.label) })?.value
            var singer = shown.first(where: { artistLabels.contains($0.label) })?.value
            if songName == nil, let first = shown.first, !isKnownOther(first.label) {
                songName = first.value
                if singer == nil, shown.count > 1, !isKnownOther(shown[1].label) { singer = shown[1].value }
            }
            guard let named = songName, !named.isEmpty else { continue }
            out.append(ShelfSong(title: named, artist: singer ?? ""))
        }
        return out
    }

    private static func isKnownOther(_ label: String) -> Bool {
        artistLabels.contains(label) || albumLabels.contains(label) || licenceWords.contains { label.contains($0) }
    }

    /// The songs of the small cards under the description and of the credits, once each: a credit that names a
    /// card's song (or the card's name with a note added) gives it its singer when the card has none.
    public static func merged(cards: [ShelfSong], credits: [ShelfSong]) -> [ShelfSong] {
        var out = cards
        for credit in credits {
            let name = YouTubeTitle.key(credit.title)
            guard !name.isEmpty else { continue }
            if let index = out.firstIndex(where: { sameSong(YouTubeTitle.key($0.title), name) }) {
                if out[index].artist.isEmpty { out[index].artist = credit.artist }
            } else {
                out.append(credit)
            }
        }
        return out
    }

    private static func sameSong(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        return short.count >= 3 && long.hasPrefix(short)
    }
}
