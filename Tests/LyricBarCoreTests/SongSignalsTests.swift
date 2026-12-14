// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class SongSignalsTests: XCTestCase {
    private func judge(category: String? = nil, shelf: [ShelfSong] = [], known: Bool = true, tags: [String] = [], title: String = "Some video", channel: String = "Some channel", lists: Bool = false) -> SongSignals.Verdict {
        SongSignals.judge(category: category, shelf: shelf, shelfKnown: known, hashtags: tags, title: title, channel: channel, listsSongs: lists)
    }

    func testMusicListedUnderTheDescriptionIsASong() {
        let shelf = [ShelfSong(title: "Kill Bill", artist: "SZA"), ShelfSong(title: "BMF", artist: "SZA")]
        XCTAssertEqual(judge(category: "Education", shelf: shelf, title: "Playlist by a shop"), .song("YouTube lists 2 songs under the description"))
    }

    func testTheCategoryHashtagsAndTitleSayMusic() {
        XCTAssertEqual(judge(category: "Music"), .song("category Music"))
        XCTAssertEqual(judge(tags: ["#doechii", "#SZA", "#Playlist"]), .song("hashtag #Playlist"))
        XCTAssertEqual(judge(tags: ["#가사"]), .song("hashtag #가사"))
        XCTAssertEqual(judge(title: "周杰倫 晴天 動態歌詞"), .song("the title says \"歌詞\""))
        XCTAssertEqual(judge(title: "Blinding Lights (Official Audio)"), .song("the title says \"official audio\""))
        XCTAssertEqual(judge(title: "The Weeknd - Starboy"), .song("the title reads \"Artist - Song\""))
        XCTAssertEqual(judge(channel: "Drake - Topic"), .song("the channel is an artist's"))
        XCTAssertEqual(judge(lists: true), .song("the description lists songs"))
    }

    func testAVideoThatSaysNothingOfMusicIsNotASong() {
        let verdict = judge(category: "Education", tags: ["#python", "#tutorial"], title: "How to learn Python in a weekend", channel: "Code School")
        guard case .notSong(let why) = verdict else { return XCTFail("\(verdict)") }
        XCTAssertTrue(why.contains("category Education"), why)
        // With no category the page's data still decides.
        guard case .notSong = judge(title: "Lecture 4: limits", channel: "A University") else { return XCTFail("a lecture was taken for a song") }
    }

    func testWithoutThePagesDataNothingIsDecided() {
        XCTAssertEqual(judge(category: "Education", known: false, title: "How to learn Python", channel: "Code School"), .unknown)
        // Music is still music without it.
        XCTAssertEqual(judge(category: "Music", known: false), .song("category Music"))
    }

    func testTheShelfReadsAsNamesForTheListReaders() {
        XCTAssertEqual(ShelfSong(title: "Kill Bill (Vocals)", artist: "SZA").line, "SZA - Kill Bill (Vocals)")
        XCTAssertEqual(ShelfSong(title: "Intro", artist: "").line, "Intro")
    }
}
