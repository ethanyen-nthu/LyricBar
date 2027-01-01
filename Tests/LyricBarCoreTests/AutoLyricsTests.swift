// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class AutoLyricsTests: XCTestCase {
    private func words(_ text: String, from start: Double, every: Double = 0.4) -> [CaptionWord] {
        text.split(separator: " ").enumerated().map { CaptionWord(time: start + Double($0.offset) * every, text: ($0.offset > 0 ? " " : "") + $0.element) }
    }

    func testLinesWithTheTimeOfEachWord() throws {
        let heard = words("the harbor lights are turning green", from: 62) + [CaptionWord(time: 66, text: "[Music]")] + words("we leave the city far behind", from: 70)
            + words("you hold the paper map between the places we will never find", from: 75) + words("night ferry carry me", from: 84)
        let record = try XCTUnwrap(AutoLyrics.record(from: heard, title: "Night Ferry", artist: "Lantern Hours", start: 60, length: 120))
        let lines = LRC.parse(record.syncedLyrics ?? "")
        XCTAssertEqual(lines.first?.text, "the harbor lights are turning green")
        XCTAssertEqual(lines.first?.time ?? 0, 2, accuracy: 0.01)
        XCTAssertEqual(lines.map(\.text).joined(separator: " "), "the harbor lights are turning green we leave the city far behind you hold the paper map between the places we will never find night ferry carry me")
        XCTAssertTrue(WordTimingUpgrade.hasWords(record))
        XCTAssertTrue(lines.allSatisfy { $0.text.count <= 48 })
        XCTAssertEqual(LyricSourceName.name(forRecordID: record.id), "YouTube's automatic captions")
    }

    func testChineseHasNoSpaces() throws {
        let text = "燈塔的光慢慢變暗我們離開這座城市你拿著紙地圖找不到的地方夜裡的渡輪帶我過海"
        let heard = text.enumerated().map { CaptionWord(time: 10 + Double($0.offset) * 0.35, text: String($0.element)) }
        let record = try XCTUnwrap(AutoLyrics.record(from: heard, title: "渡輪", artist: "", length: 100))
        XCTAssertEqual(LRC.parse(record.syncedLyrics ?? "").map(\.text).joined(), text)
    }

    func testAFewWordsAreNoLyrics() {
        XCTAssertNil(AutoLyrics.record(from: words("oh yeah", from: 3), title: "", artist: "", length: 200))
        XCTAssertNil(AutoLyrics.record(from: (0..<60).map { CaptionWord(time: Double($0) * 4, text: "[Music]") }, title: "", artist: "", length: 240))
        // Spread thin over ten minutes: somebody says something now and then.
        XCTAssertNil(AutoLyrics.record(from: (0..<30).map { CaptionWord(time: Double($0) * 20, text: "word\($0)") }, title: "", artist: "", length: 600))
        // A bracket nobody closes does not swallow the song.
        XCTAssertNotNil(AutoLyrics.record(from: [CaptionWord(time: 0, text: "[Music")] + words("a long line of words that goes on and on without an end to close what was opened before it began somewhere else entirely so it has to be seen", from: 1)
            + words("a long line of words that goes on and on without an end to close what was opened before", from: 30), title: "", artist: "", length: 100) ?? LRCLIBRecord(id: 0))
    }

    func testNamesWithAccentsAndInTwoLanguages() {
        let lrc = (0..<12).map { String(format: "[%02d:%02d.00]line %d of it", $0 * 15 / 60, $0 * 15 % 60, $0) }.joined(separator: "\n")
        func fits(_ track: String, _ artist: String, _ title: String, _ length: Double = 261, _ video: Double = 274) -> Bool {
            YouTubeTitle.studioFit(LRCLIBRecord(id: 1, trackName: track, artistName: artist, duration: length, syncedLyrics: lrc), for: .init(title: title, channel: "x"), duration: video) != nil
        }
        XCTAssertTrue(fits("夢 - Yume", "GReeeeN", "GReeeeN - Yume (Official Video)"))
        XCTAssertFalse(fits("夢 - Yume", "GReeeeN", "Somebody - Yume (Official Video)"))
        XCTAssertFalse(fits("Yume Note", "GReeeeN", "GReeeeN - Yume (Official Video)"))
        XCTAssertTrue(fits("Divin Amour", "Adorons L'eternel & Alain Moloto - Athom's Mbuma", "Alain Moloto & Adorons L'éternel - Divin Amour", 428, 441))
        XCTAssertEqual(ChineseScript.matchKey("Adorons L'éternel"), ChineseScript.matchKey("Adorons L'Eternel"))
        XCTAssertNotEqual(ChineseScript.matchKey("がき"), ChineseScript.matchKey("かき"))
    }
}
