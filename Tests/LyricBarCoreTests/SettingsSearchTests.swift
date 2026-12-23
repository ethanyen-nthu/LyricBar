// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class SettingsSearchTests: XCTestCase {
    private let entries = [
        SettingsSearch.Entry(titles: ["Font"], words: ["typeface letters"], places: ["Floating window", "Type"]),
        SettingsSearch.Entry(titles: ["播放聲音", "Play the sound on"], words: ["airpods bluetooth speaker headphones output device"], places: ["Sound"]),
        SettingsSearch.Entry(titles: ["Equalizer"], words: ["eq bass treble"], places: ["Sound"]),
        SettingsSearch.Entry(titles: ["Hide when paused"], words: ["stop"], places: ["General", "Visibility"]),
        SettingsSearch.Entry(titles: ["Font size"], places: ["Top bar", "Text"]),
    ]

    private func best(_ query: String) -> Int? { SettingsSearch.find(query, in: entries).first }

    func testTheExactNameComesFirst() {
        XCTAssertEqual(SettingsSearch.find("font", in: entries), [0, 4])
        XCTAssertEqual(best("Font size"), 4)
    }

    func testOtherWordsFindIt() {
        XCTAssertEqual(best("airpods"), 1)
        XCTAssertEqual(best("bluetooth speaker"), 1)
        XCTAssertEqual(best("bass"), 2)
    }

    func testTheBeginningOfAWordIsEnough() {
        XCTAssertEqual(best("equ"), 2)
        XCTAssertEqual(best("headph"), 1)
    }

    func testWordsInAnyOrderAndAWholeQuestion() {
        XCTAssertEqual(best("paused hide"), 3)
        XCTAssertEqual(best("how do I change the font"), 0)
    }

    func testASlipOfTheFingersIsForgiven() {
        XCTAssertEqual(best("equalzier"), 2)
        XCTAssertEqual(best("bluetoth"), 1)
        XCTAssertEqual(best("pasued"), 3)
    }

    func testTheShorterNameWinsBetweenEquals() {
        let two = [SettingsSearch.Entry(titles: ["Apple Music's equalizer"]), SettingsSearch.Entry(titles: ["Equalizer"])]
        XCTAssertEqual(SettingsSearch.find("equalzier", in: two), [1, 0])
        XCTAssertEqual(SettingsSearch.find("equalizer", in: two), [1, 0])
    }

    func testEitherChineseScript() {
        XCTAssertEqual(best("聲音"), 1)
        XCTAssertEqual(best("声音"), 1)
    }

    func testEveryWordMustMatch() {
        XCTAssertNil(best("font bluetooth"))
        XCTAssertNil(best("zzzz"))
    }

    func testNothingTypedFindsNothing() {
        XCTAssertTrue(SettingsSearch.find("  ", in: entries).isEmpty)
        XCTAssertTrue(SettingsSearch.find("?!", in: entries).isEmpty)
    }

    func testThePageNameFindsWhatIsOnItAfterBetterMatches() {
        XCTAssertEqual(Set(SettingsSearch.find("sound", in: entries)), [1, 2])
    }

    func testDistanceCountsASwapAsOne() {
        XCTAssertEqual(SettingsSearch.distance(Array("pasued"), Array("paused")), 1)
        XCTAssertEqual(SettingsSearch.distance(Array("font"), Array("front")), 1)
        XCTAssertEqual(SettingsSearch.distance([], Array("abc")), 3)
    }
}
