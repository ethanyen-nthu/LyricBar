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
}
