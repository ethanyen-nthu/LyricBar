// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class TrackListTests: XCTestCase {
    private func parse(_ text: String, _ duration: Double = 1500) -> [TrackList.Entry]? {
        TrackList.parse(description: text, duration: duration)
    }

    func testTimeThenName() {
        let list = parse("""
        Tracklist
        0:00 Eve - Kaikai Kitan
        3:40 YOASOBI - Yoru ni Kakeru
        7:22 Ado - Usseewa
        11:05 Kenshi Yonezu - Lemon (feat. Someone)
        15:30 LiSA - Gurenge
        """, 1200)
        XCTAssertEqual(list?.count, 5)
        XCTAssertEqual(list?.first?.text, "Eve - Kaikai Kitan")
        XCTAssertEqual(list?[3].text, "Kenshi Yonezu - Lemon (feat. Someone)")
        XCTAssertEqual(list?[1].start, 220)
        XCTAssertEqual(list?[1].end, 442)
        XCTAssertEqual(list?.last?.end, 1200)
    }

    func testNumbersBracketsAndRanges() {
        let list = parse("""
        1. [0:00] Song One
        2. [4:10] Song Two
        03) (8:30) Song Three
        4 - 12:45 - 16:00 Song Four
        """, 1200)
        XCTAssertEqual(list?.map(\.text), ["Song One", "Song Two", "Song Three", "Song Four"])
        XCTAssertEqual(list?.map(\.start), [0, 250, 510, 765])
    }

    func testTimeAtTheEnd() {
        let list = parse("""
        Song One - 0:00
        Song Two (4:10)
        Song Three 8:30
        """, 1000)
        XCTAssertEqual(list?.map(\.text), ["Song One", "Song Two", "Song Three"])
    }

    func testHours() {
        let list = parse("""
        0:00 First
        25:10 Second
        1:02:03 Third
        """, 7200)
        XCTAssertEqual(list?.map(\.start), [0, 1510, 3723])
    }

    func testTheFirstSongStartsTheVideo() {
        let list = parse("""
        0:07 First
        4:00 Second
        8:00 Third
        """, 900)
        XCTAssertEqual(list?.first?.start, 0)
    }

    func testOnlyLongVideos() {
        let text = "0:00 Song A\n3:00 Song B\n6:00 Song C"
        XCTAssertNotNil(parse(text, 700))
        XCTAssertNil(parse(text, 240), "a three-minute song with section times is still one song")
    }

    func testNeedsThreeSongs() {
        XCTAssertNil(parse("0:00 First\n8:00 Second", 1000))
    }

    func testPartsOfOneSongAreNotSongs() {
        XCTAssertNil(parse("0:00 Intro\n0:30 Verse\n1:00 Chorus\n1:30 Bridge", 700))
    }

    func testOtherTimesInTheDescriptionAreLeftOut() {
        let list = parse("""
        New video every day at 18:00 sharp
        Follow me 9:30 (my time)
        0:00 Song A
        4:00 Song B
        8:00 Song C
        1:00 Join the channel for more
        """, 900)
        XCTAssertEqual(list?.map(\.text), ["Song A", "Song B", "Song C"])
    }

    func testChineseAndJapaneseNames() {
        let list = parse("""
        00:00 周杰倫 - 晴天
        04:29 田馥甄 - 小幸運
        08:53 YOASOBI「夜に駆ける」
        """, 1200)
        XCTAssertEqual(list?.map(\.text), ["周杰倫 - 晴天", "田馥甄 - 小幸運", "YOASOBI「夜に駆ける」"])
    }

    func testWhichSongIsPlaying() {
        let list = parse("0:00 Song A\n4:00 Song B\n8:00 Song C", 900)!
        XCTAssertEqual(TrackList.index(in: list, at: 0), 0)
        XCTAssertEqual(TrackList.index(in: list, at: 239.9), 0)
        XCTAssertEqual(TrackList.index(in: list, at: 240), 1)
        XCTAssertEqual(TrackList.index(in: list, at: 899), 2)
        XCTAssertEqual(TrackList.index(in: list, at: 5000), 2)
    }

    func testNoList() {
        XCTAssertNil(parse("Thanks for watching. Subscribe!", 1500))
        XCTAssertNil(parse("", 1500))
    }

    /// The description of a real compilation video: six songs, times with a leading zero, a double space.
    func testACompilationVideoDescription() {
        let list = parse("""
        00:00 Kendrick Lamar - LOVE. FEAT. ZACARI
        03:33 Post Malone, Swae Lee -  Sunflower
        06:11 Frank Ocean - Pink + White
        09:16 Frank Ocean - Thinkin Bout You
        12:36 Kanye West, PARTYNEXTDOOR - Ghost Town
        17:08 Kanye West, Pusha T - Runaway
        """, 1576)
        XCTAssertEqual(list?.map(\.start), [0, 213, 371, 556, 756, 1028])
        XCTAssertEqual(list?.map(\.text), [
            "Kendrick Lamar - LOVE. FEAT. ZACARI", "Post Malone, Swae Lee -  Sunflower", "Frank Ocean - Pink + White",
            "Frank Ocean - Thinkin Bout You", "Kanye West, PARTYNEXTDOOR - Ghost Town", "Kanye West, Pusha T - Runaway",
        ])
        XCTAssertEqual(list.flatMap { TrackList.index(in: $0, at: 400) }, 2)
        XCTAssertEqual(list?.last?.end, 1576)
    }

    func testTextWithNoLineBreaks() {
        let list = parse("Tracklist 00:00 Kendrick Lamar - LOVE. 03:33 Post Malone - Sunflower 06:11 Frank Ocean - Pink + White 09:16 Frank Ocean - Thinkin Bout You", 1000)
        XCTAssertEqual(list?.map { $0.start }, [0, 213, 371, 556])
        XCTAssertEqual(list?[1].text, "Post Malone - Sunflower")
    }
}
