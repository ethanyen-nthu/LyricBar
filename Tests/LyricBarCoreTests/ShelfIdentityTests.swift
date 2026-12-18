// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

private func shelfRecord(_ id: Int, title: String, artist: String, length: Double) -> LRCLIBRecord {
    let times: [Double] = [12.5, 20, 27.5, 35, 42.5, 50, 57.5, 65, 72.5, 80, 87.5, 95]
    let text = times.enumerated().map { index, time in
        String(format: "[%02d:%05.2f]line %d", Int(time) / 60, time.truncatingRemainder(dividingBy: 60), index)
    }.joined(separator: "\n")
    return LRCLIBRecord(id: id, trackName: title, artistName: artist, albumName: nil, duration: length, plainLyrics: nil, syncedLyrics: text)
}

final class ShelfIdentityTests: XCTestCase {
    private let record = shelfRecord(1, title: "Midnight Train", artist: "Example Band", length: 202)

    func testTheSongYouTubeListsIsTheSongWhateverTheTitleSays() {
        let plain = YouTubeTitle.VideoText(title: "Totally Different Words (Official Video)", channel: "Some Label")
        XCTAssertNil(YouTubeTitle.score(record, for: plain, duration: 203), "nothing in the title or the channel names the song")
        let listed = YouTubeTitle.VideoText(title: "Totally Different Words (Official Video)", channel: "Some Label",
                                            music: [ShelfSong(title: "Midnight Train", artist: "Example Band")])
        XCTAssertNotNil(YouTubeTitle.score(record, for: listed, duration: 203))
        XCTAssertTrue(YouTubeTitle.isSong(record, in: listed))
    }

    func testAnotherListedSongIsNotThisOne() {
        let listed = YouTubeTitle.VideoText(title: "Totally Different Words", channel: "Some Label",
                                            music: [ShelfSong(title: "Another Tune", artist: "Example Band")])
        XCTAssertNil(YouTubeTitle.score(record, for: listed, duration: 203))
    }

    func testAListedSongByAnotherArtistIsNotThisOne() {
        let listed = YouTubeTitle.VideoText(title: "Midnight Train (Official Video)", channel: "Some Label",
                                            music: [ShelfSong(title: "Midnight Train", artist: "Someone Else")])
        // The name stands in the title, but nothing says it is this artist's: a name this short is not enough alone.
        let short = shelfRecord(2, title: "Train", artist: "Example Band", length: 202)
        XCTAssertNil(YouTubeTitle.score(short, for: listed, duration: 203))
    }

    func testTheListedSongIsOneOfTheFirstReadings() {
        let video = YouTubeTitle.VideoText(title: "Totally Different Words", channel: "Some Label",
                                           music: [ShelfSong(title: "Midnight Train", artist: "Example Band")])
        let guesses = YouTubeTitle.candidates(video)
        XCTAssertTrue(guesses.prefix(3).contains { $0.title == "Midnight Train" && $0.artist == "Example Band" })
    }

    func testAVideoWithoutAListingIsReadAsBefore() {
        let video = YouTubeTitle.VideoText(title: "Example Band - Midnight Train (Official Video)", channel: "Example Band")
        XCTAssertTrue(video.music.isEmpty)
        XCTAssertNotNil(YouTubeTitle.score(record, for: video, duration: 202))
    }

    // MARK: A title written to catch the eye, and the music section that names the song

    private let clickbait = YouTubeTitle.VideoText(
        title: "只有原唱才能超越原唱！星河回响，林远的嗓音太绝了！",
        channel: "某个频道"
    )

    func testTheSingersAliasInBracketsDoesNotHideTheSinger() {
        let aliased = shelfRecord(3, title: "星河回响", artist: "林远（Lin Yuan）", length: 277)
        XCTAssertTrue(YouTubeTitle.isSong(aliased, in: clickbait), "the name before the bracket is in the title")
        XCTAssertNil(YouTubeTitle.score(aliased, for: clickbait, duration: 269), "8 s is too far for a copy timed to this video")
        XCTAssertNotNil(YouTubeTitle.studioFit(aliased, for: clickbait, duration: 269), "but it is the studio recording of the song")
    }

    func testArtistNamesAreKeptApartAtSeparatorsAndBrackets() {
        XCTAssertEqual(YouTubeTitle.artistKeys(of: "林远（Lin Yuan）"), ["林远linyuan", "林远"])
        let keys = YouTubeTitle.artistKeys(of: "Example Band & Other Singer")
        XCTAssertTrue(keys.contains("examplebandothersinger") && keys.contains("exampleband") && keys.contains("othersinger"))
        XCTAssertEqual(YouTubeTitle.artistKeys(of: "AB"), ["ab"], "a name this short says nothing alone")
    }

    func testAChineseTitleIsCutAtItsPunctuationForTheSearch() {
        let texts = YouTubeTitle.searchTexts(clickbait)
        XCTAssertTrue(texts.contains("星河回响"), "\(texts)")
        XCTAssertFalse(texts.contains { $0.hasSuffix("！") || $0.hasSuffix("，") }, "\(texts)")
        let series = YouTubeTitle.searchTexts(.init(title: "某剧·星河回响，林远", channel: "某个频道"))
        XCTAssertTrue(series.contains("某剧·星河回响") && series.contains("星河回响"), "\(series)")
    }

    func testAListedNameWithANoteAddedIsTheSameSong() {
        let listed = YouTubeTitle.VideoText(title: "Totally Different Words", channel: "Some Label",
                                            music: [ShelfSong(title: "Midnight Train (Radio Edit)", artist: "Example Band")])
        XCTAssertNotNil(YouTubeTitle.score(record, for: listed, duration: 203))
        let remix = shelfRecord(4, title: "Midnight Train Remix", artist: "Example Band", length: 202)
        let plain = YouTubeTitle.VideoText(title: "Totally Different Words", channel: "Some Label",
                                           music: [ShelfSong(title: "Midnight Train", artist: "Example Band")])
        XCTAssertNil(YouTubeTitle.score(remix, for: plain, duration: 203), "a remix is not the song that is listed")
    }

    func testTheListedSongStandsInForATitleThatNamesNoSong() {
        let parsed = YouTubeTitle.parse(title: clickbait.title, channel: clickbait.channel)
        let guess = YouTubeTitle.listedSong([ShelfSong(title: "星河回响", artist: "林远")], title: clickbait.title, channel: clickbait.channel,
                                            category: nil, duration: 269, parsed: parsed)
        XCTAssertEqual(guess?.title, "星河回响")
        XCTAssertEqual(guess?.artist, "林远")
    }

    func testTheListedSongIsLeftAloneWhenTheTitleAlreadyGaveIt() {
        let video = YouTubeTitle.VideoText(title: "Example Band - Midnight Train (Official Video)", channel: "Example Band")
        let parsed = YouTubeTitle.parse(title: video.title, channel: video.channel)
        XCTAssertNil(YouTubeTitle.listedSong([ShelfSong(title: "Midnight Train", artist: "Example Band")], title: video.title, channel: video.channel,
                                             category: "Music", duration: 202, parsed: parsed))
    }

    func testMusicHeardBehindAnotherVideoIsNotItsSong() {
        let title = "My weekend in the city"
        let parsed = YouTubeTitle.parse(title: title, channel: "Some Vlogger")
        let shelf = [ShelfSong(title: "Midnight Train", artist: "Example Band")]
        XCTAssertNil(YouTubeTitle.listedSong(shelf, title: title, channel: "Some Vlogger", category: "People & Blogs", duration: 300, parsed: parsed),
                     "nothing says the video is this song")
        XCTAssertEqual(YouTubeTitle.listedSong(shelf, title: title, channel: "Some Vlogger", category: "Music", duration: 300, parsed: parsed)?.title, "Midnight Train")
    }

    func testListsAndLongVideosAreNotReadAsOneSong() {
        let parsed = YouTubeTitle.parse(title: clickbait.title, channel: clickbait.channel)
        let song = ShelfSong(title: "星河回响", artist: "林远")
        let other = ShelfSong(title: "另一首歌", artist: "林远")
        XCTAssertNil(YouTubeTitle.listedSong([song, other, ShelfSong(title: "第三首", artist: "林远")], title: clickbait.title, channel: clickbait.channel,
                                             category: "Music", duration: 269, parsed: parsed))
        XCTAssertNil(YouTubeTitle.listedSong([song], title: clickbait.title, channel: clickbait.channel, category: "Music", duration: 3600, parsed: parsed))
        XCTAssertNil(YouTubeTitle.listedSong([], title: clickbait.title, channel: clickbait.channel, category: "Music", duration: 269, parsed: parsed))
        // Two listed songs: the one the title names is taken; with none named, nothing is chosen.
        XCTAssertEqual(YouTubeTitle.listedSong([other, song], title: clickbait.title, channel: clickbait.channel, category: nil, duration: 269, parsed: parsed)?.title, "星河回响")
        XCTAssertNil(YouTubeTitle.listedSong([other, ShelfSong(title: "第三首", artist: "林远")], title: clickbait.title, channel: clickbait.channel,
                                             category: "Music", duration: 269, parsed: parsed))
    }

    func testTheCopysOwnNamesAreAskedAboutWhenTheVideosAreNot() {
        let copy = LRCLIBRecord(id: 9, trackName: "星河回响", artistName: "林远（Lin Yuan）", albumName: "某专辑", duration: 277,
                                plainLyrics: nil, syncedLyrics: "[00:10.00]line")
        let query = TrackQuery(title: "只有原唱才能超越原唱！星河回响，", artist: "某个频道", album: "", duration: 269)
        let named = LyricsProvider.queryNamedBy(copy, like: query)
        XCTAssertEqual(named?.title, "星河回响")
        XCTAssertEqual(named?.artist, "林远", "the bracketed alias is left off")
        XCTAssertEqual(named?.album, "某专辑")
        XCTAssertEqual(named?.duration, 269)
        XCTAssertNil(LyricsProvider.queryNamedBy(copy, like: TrackQuery(title: "星河回响", artist: "林远", album: "", duration: 269)),
                     "nothing to add when the query already says it")
    }
}
