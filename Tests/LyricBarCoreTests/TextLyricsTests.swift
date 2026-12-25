// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// Every lyric line here is made up.
final class TextLyricsTests: XCTestCase {
    private let verse = ["paper boats are leaving now", "seven lanterns on the hill", "nobody told the river", "carry all my letters home",
                         "winter kitchens smell of rain", "open every window wide", "copper bells are ringing low", "follow me across the bridge"]
    private let hanVerse = ["紙船慢慢離開岸邊", "山上有七盞燈", "沒有人告訴河流", "把我的信帶回家", "冬天的廚房有雨的味道", "把每扇窗都打開", "銅鐘低低地響", "跟我走過那座橋"]

    func testOnlySungLinesAreKept() {
        let text = "[Verse 1]\npaper boats are leaving now\n\nChorus:\nseven lanterns on the hill\n作詞：某人\n(Repeat)\n♪\nnobody told the river"
        XCTAssertEqual(TextLyrics.lines(in: text), ["paper boats are leaving now", "seven lanterns on the hill", "nobody told the river"])
    }

    func testHeardLinesBecomeTimedLyricsWithWords() throws {
        var heard: [Int: WordEar.Line] = [:]
        for (i, line) in verse.enumerated() {
            let count = LineProgress.tokens(line).count
            heard[i] = WordEar.Line(starts: (0..<count).map { 61 + Double(i) * 4 + Double($0) * 0.5 }, score: i == 3 ? -7 : -2)
        }
        let lines = LRC.parse(try XCTUnwrap(TextLyrics.timed(verse, heard: heard)))
        XCTAssertEqual(lines.map(\.text), verse)
        XCTAssertEqual(lines.map(\.time), (0..<8).map { 61 + Double($0) * 4 })
        XCTAssertEqual(lines[1].words.map(\.time), [65, 65.5, 66, 66.5, 67])
        XCTAssertTrue(lines[3].words.isEmpty, "a line that was hardly heard has no word times")
        XCTAssertNil(TextLyrics.timed(Array(verse.prefix(4)), heard: heard))
    }

    func testLyricsUnderAHeadingInADescription() throws {
        let text = "Listen to the new single: https://example.com/song\n\n▌歌詞 Lyrics ▌\n作詞：某人\n作曲：某人\n\n" + hanVerse.joined(separator: "\n") + "\n\n" + hanVerse.joined(separator: "\n")
            + "\n\n導演：某人\n製片：某人\nhttps://example.com"
        let found = try XCTUnwrap(DescriptionLyrics.find(in: text, han: true))
        XCTAssertEqual(found.components(separatedBy: "\n"), hanVerse + hanVerse)
    }

    func testLyricsWithoutAHeadingNeedALongRun() {
        let song = (verse + verse + verse).joined(separator: "\n")
        XCTAssertEqual(DescriptionLyrics.find(in: "The new video.\n\n" + song + "\n\nSubscribe: https://example.com", han: false)?.components(separatedBy: "\n").count, 24)
        XCTAssertNil(DescriptionLyrics.find(in: "The new video.\n\n" + verse.joined(separator: "\n") + "\n\nhttps://example.com", han: false))
    }

    func testATranslationUnderEachLineIsLeftOut() throws {
        let both = zip(hanVerse, verse).flatMap { [$0, $1] }
        let text = "歌詞\n" + both.joined(separator: "\n")
        XCTAssertEqual(try XCTUnwrap(DescriptionLyrics.find(in: text, han: true)).components(separatedBy: "\n"), hanVerse)
        XCTAssertEqual(try XCTUnwrap(DescriptionLyrics.find(in: text, han: false)).components(separatedBy: "\n"), verse)
    }

    func testListsAndCreditsAreNotLyrics() {
        let songs = (1...20).map { "\($0). Some Singer - Song \($0)" }.joined(separator: "\n")
        XCTAssertNil(DescriptionLyrics.find(in: "Tracklist\n" + songs, han: false))
        let crew = (1...20).map { "Role \($0): Somebody" }.joined(separator: "\n")
        XCTAssertNil(DescriptionLyrics.find(in: "Credits\n" + crew, han: false))
        XCTAssertNil(DescriptionLyrics.find(in: "A short description.", han: false))
    }

    func testVocaDBNeedsTheNameTheSingerAndTheLength() throws {
        let text = verse.joined(separator: "\\n")
        let json = Data("""
        {"items":[
          {"name":"紙の船","additionalNames":"Kami no Fune, Paper Boat","artistString":"Somebody feat. 初音ミク","lengthSeconds":200,"lyrics":[{"translationType":"Translation","value":"x"},{"translationType":"Original","value":"\(text)"}]}
        ],"totalCount":1}
        """.utf8)
        func pick(_ title: String, _ artist: String, _ length: Double, video: Bool = false) -> LRCLIBRecord? {
            VocaDBSource.pick(from: json, title: title, for: TrackQuery(title: title, artist: artist, album: "", duration: length), isVideo: video)
        }
        XCTAssertEqual(pick("紙の船", "Somebody", 202)?.id, VocaDBSource.recordID)
        XCTAssertNotNil(pick("Paper Boat", "初音ミク", 201))
        XCTAssertNil(pick("Paper Boat", "Another Singer", 200))
        XCTAssertNil(pick("Paper Boat", "Somebody", 212))
        XCTAssertNotNil(pick("Paper Boat", "Somebody", 212, video: true))
        XCTAssertEqual(LyricSourceName.name(forRecordID: VocaDBSource.recordID), "VocaDB")
        XCTAssertEqual(LyricSourceName.name(forRecordID: DescriptionLyrics.recordID), "the video's description")
    }
}
