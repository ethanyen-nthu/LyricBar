// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// Titles the live check against the lyric database showed the app reading wrongly.
final class TitleFixesTests: XCTestCase {
    private func parse(_ title: String, _ channel: String = "") -> YouTubeTitle.Guess {
        YouTubeTitle.parse(title: title, channel: channel)
    }

    private func record(_ name: String, _ artist: String, _ length: Double) -> LRCLIBRecord {
        LRCLIBRecord(id: 1, trackName: name, artistName: artist, albumName: nil, duration: length, plainLyrics: nil, syncedLyrics: "[00:01.00]one\n[00:05.00]two")
    }

    func testALabelBeforeTheTitleIsNotTheArtist() {
        let guess = parse("Lyrics | Alan Walker - Faded", "Lyric Studio")
        XCTAssertEqual(guess.title, "Faded")
        XCTAssertEqual(guess.artist, "Alan Walker")
        let official = parse("Official Video: Dua Lipa - Levitating", "Dua Lipa")
        XCTAssertEqual(official.title, "Levitating")
        XCTAssertEqual(official.artist, "Dua Lipa")
    }

    func testASongInQuotesAfterTheArtist() {
        let guess = parse("aespa 에스파 'Supernova' MV", "SMTOWN")
        XCTAssertEqual(guess.title, "Supernova")
        XCTAssertEqual(guess.artist, "aespa 에스파")
        let curly = parse("Rosalía “DESPECHÁ”", "Rosalía")
        XCTAssertEqual(curly.title, "DESPECHÁ")
        XCTAssertEqual(curly.artist, "Rosalía")
    }

    func testQuotesAndApostrophesInsideATitleAreLeftAlone() {
        XCTAssertEqual(parse("Artist - Song 'Remix'", "Artist").title, "Song 'Remix")
        XCTAssertEqual(parse("Don't Stop the Music", "Rihanna").title, "Don't Stop the Music")
    }

    func testSongByArtistWhenTheUploaderIsTheArtist() {
        let guess = parse("Anti-Hero by Taylor Swift", "Taylor Swift")
        XCTAssertEqual(guess.title, "Anti-Hero")
        XCTAssertEqual(guess.artist, "Taylor Swift")
        // "by" inside a title is not a split when the uploader is someone else.
        let stand = parse("Stand by Me", "Ben E. King")
        XCTAssertEqual(stand.title, "Stand by Me")
    }

    func testASideNoteIsDropped() {
        XCTAssertEqual(parse("NewJeans (뉴진스) 'Ditto' Official MV (side A)", "HYBE LABELS").title, "Ditto")
    }

    func testAnArtistThatIsOnlyTheTrackNameAgainDoesNotVouchForTheMatch() {
        // "=LOVE" by "=LOVE" is not the song in 魏如萱's video just because the word "love" is in its title.
        let video = YouTubeTitle.VideoText(title: "魏如萱 waa wei【你啊你啊 Oh my love】Official Music Video", channel: "魏如萱 waa wei")
        XCTAssertNil(YouTubeTitle.score(record("=LOVE", "=LOVE", 328), for: video, duration: 325))
        // A real match still counts.
        XCTAssertNotNil(YouTubeTitle.score(record("你啊你啊", "魏如萱", 325), for: video, duration: 325))
    }

    func testTheChineseWordsAloneAreTriedForAMixedTitle() {
        let q = TrackQuery(title: "七里香 Qi-Li-Xiang", artist: "周杰倫 Jay Chou", album: "", duration: 300).cjkHead()
        XCTAssertEqual(q?.title, "七里香")
        XCTAssertEqual(q?.artist, "周杰倫")
        XCTAssertEqual(TrackQuery(title: "日不落 Daylight Never Fades", artist: "Jolin Tsai 蔡依林", album: "", duration: 1).cjkHead()?.artist, "蔡依林")
        XCTAssertNil(TrackQuery(title: "Dynamite", artist: "BTS (방탄소년단)", album: "", duration: 1).cjkHead())
        XCTAssertNil(TrackQuery(title: "Pretender", artist: "Official髭男dism", album: "", duration: 1).cjkHead())
        XCTAssertNil(TrackQuery(title: "Blinding Lights", artist: "The Weeknd", album: "", duration: 1).cjkHead())
    }

    func testANoteInTitleBracketsIsDroppedButASongIsKept() {
        let note = parse("【高音质】周杰伦 - 晴天 『歌词版』", "经典老歌")
        XCTAssertEqual(note.title, "晴天")
        XCTAssertEqual(note.artist, "周杰伦")
        let song = parse("周杰倫《Live and Let Die》", "周杰倫")
        XCTAssertEqual(song.title, "Live and Let Die")
    }

    func testTheSongBeforeTheArtistInBrackets() {
        let guess = parse("《十年》陳奕迅 動態歌詞", "動態歌詞庫")
        XCTAssertEqual(guess.title, "十年")
        XCTAssertEqual(guess.artist, "陳奕迅")
    }
}

final class TitleNestedBracketTests: XCTestCase {
    func testASongBracketInsideANoteIsNotTheSong() {
        let guess = YouTubeTitle.parse(title: "小幸運 - 田馥甄 (電影《我的少女時代》主題曲)", channel: "影視金曲")
        // Which side is the song cannot be told from "A - B" alone (the lookup tries both ways),
        // but the film's name inside the note is neither of them.
        XCTAssertEqual(Set([guess.title, guess.artist]), Set(["小幸運", "田馥甄"]))
    }

    // MARK: A name and its translation without a space, and a clip that names the song but not its singer

    func testANameWithItsTranslationAttachedIsAlsoLookedUpAlone() throws {
        XCTAssertEqual(TrackQuery.cjkWords("楓Maple Leaf"), "楓")
        XCTAssertEqual(TrackQuery.cjkWords("Maple Leaf楓"), "楓")
        XCTAssertNil(TrackQuery.cjkWords("我的OK繃"), "Latin letters inside a name belong to it")
        XCTAssertNil(TrackQuery.cjkWords("Maple Leaf"))
        let video = YouTubeTitle.VideoText(title: "周杰倫 Jay Chou【楓Maple Leaf 】-Official Music Video", channel: "周杰倫 Jay Chou")
        XCTAssertTrue(YouTubeTitle.candidates(video).prefix(2).contains { $0.title == "楓" && $0.artist == "周杰倫" })
        XCTAssertNotNil(YouTubeTitle.score(copy(1, "枫", "周杰伦", 277, words: "made up line"), for: video, duration: 276), "one character is a name when it stands in brackets of its own")
        XCTAssertNil(YouTubeTitle.score(copy(2, "枫", "Somebody", 277, words: "made up line"), for: video, duration: 276))
    }

    private let clip = YouTubeTitle.VideoText(title: "【纯享】全场飙泪合唱《后来》某某某哭成泪人 | 某节目 EP3 2023 | SomeTV", channel: "Some Channel")

    private func copy(_ id: Int, _ name: String, _ artist: String, _ length: Double, words: String, shift: Double = 0) -> LRCLIBRecord {
        let lines = (0..<12).map { i in String(format: "[%02d:%05.2f]%@ number %d", (20 + i * 15) / 60, Double((20 + i * 15) % 60) + shift, words, i) }
        return LRCLIBRecord(id: id, trackName: name, artistName: artist, albumName: nil, duration: length, plainLyrics: nil, syncedLyrics: lines.joined(separator: "\n"))
    }

    func testAClipThatNamesTheSongButNotItsSingerGetsTheWordsMostCopiesShare() throws {
        var records = (0..<5).map { copy($0, "後來", $0 < 3 ? "First Singer" : "Other Singer", 340, words: "made up line") }
        records.append(copy(9, "后来", "Third Singer", 285, words: "another song"))
        let picked = try XCTUnwrap(SharedWords.pick(among: records, for: clip, duration: 283))
        XCTAssertTrue(picked.id < 5, "not the one that is only nearer in length")
    }

    func testAClipWhoseSongNameManySongsShareGetsNothing() {
        let mixed = (0..<6).map { copy($0, "后来", "Singer \($0)", 300, words: "song \($0 / 2) line") }
        XCTAssertNil(SharedWords.pick(among: mixed, for: clip, duration: 283))
        let same = (0..<6).map { copy($0, "后来", "Singer", 300, words: "made up line") }
        let own = YouTubeTitle.VideoText(title: "Nobody《后来》Official MV", channel: "Nobody")
        XCTAssertNil(SharedWords.pick(among: same, for: own, duration: 283), "a singer's own video of that name can be a song of his own")
        XCTAssertNil(SharedWords.pick(among: Array(same.prefix(3)), for: clip, duration: 283), "three copies are too few to go by")
    }
}
