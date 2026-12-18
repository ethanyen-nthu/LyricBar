// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class FirstLineListeningTests: XCTestCase {
    private let lyrics: [(time: Double, text: String)] = [
        (12, "silver rivers wander through the valley"),
        (17, "lanterns float above the sleeping harbor"),
        (22, "copper bridges whisper to the morning"),
        (28, "paper kites are chasing every shadow"),
        (33, "marble clocks forget the winter evening"),
        (39, "crimson orchards dream of distant thunder"),
    ]

    /// The words of a line as speech recognition would hand them in, one every half second from `start`;
    /// the first `skipping` of them are not heard at all (the rest keep their times).
    private func heard(_ text: String, from start: Double, skipping: Int = 0) -> [CaptionWord] {
        var out: [CaptionWord] = []
        for (index, word) in text.split(separator: " ").enumerated() where index >= skipping {
            out.append(CaptionWord(time: start + 0.5 * Double(index), text: String(word)))
        }
        return out
    }

    func testAFirstLineHeardWholeGivesTheShift() throws {
        let found = try XCTUnwrap(FirstLineListening.find(lines: lyrics, heard: heard(lyrics[0].text, from: 14)))
        XCTAssertEqual(found.offset, 2.0, accuracy: 0.11)
        XCTAssertEqual(found.line, 0)
        XCTAssertEqual(found.agreeing, 1)
    }

    func testALongIntroIsFoundToo() throws {
        let found = try XCTUnwrap(FirstLineListening.find(lines: lyrics, heard: heard(lyrics[0].text, from: 52.5)))
        XCTAssertEqual(found.offset, 40.5, accuracy: 0.11)
    }

    func testAFirstLineHeardOnlyInPartIsNotBelievedAlone() {
        // Two of its words missed: three of five is not enough for one line on its own.
        XCTAssertNil(FirstLineListening.find(lines: lyrics, heard: heard(lyrics[0].text, from: 14, skipping: 2)))
    }

    func testTwoLinesThatAgreeAreBelievedEvenWhenTheFirstWasHeardInPart() throws {
        let words = heard(lyrics[0].text, from: 14, skipping: 2) + heard(lyrics[1].text, from: 19)
        let found = try XCTUnwrap(FirstLineListening.find(lines: lyrics, heard: words))
        XCTAssertEqual(found.offset, 2.0, accuracy: 0.4)
        XCTAssertEqual(found.agreeing, 2)
    }

    func testTwoLinesThatDisagreeAreNotBelieved() {
        let words = heard(lyrics[0].text, from: 14, skipping: 2) + heard(lyrics[1].text, from: 40, skipping: 2)
        XCTAssertNil(FirstLineListening.find(lines: lyrics, heard: words))
    }

    func testWordsThatAreNotInTheLyricsSayNothing() {
        let noise = ["la", "oh", "hello", "goodbye", "tonight", "forever", "baby", "again"].enumerated().map { CaptionWord(time: 13 + Double($0.offset), text: $0.element) }
        XCTAssertNil(FirstLineListening.find(lines: lyrics, heard: noise))
        XCTAssertNil(FirstLineListening.find(lines: lyrics, heard: []))
    }

    func testAShiftBeyondTheRangeIsIgnored() {
        XCTAssertNil(FirstLineListening.find(lines: lyrics, heard: heard(lyrics[0].text, from: 12 + 400)))
    }

    func testOnlyTheLinesNearTheTopAreTried() {
        // A line from far down the song (a chorus that is sung again) is not taken for the first line.
        var many: [(time: Double, text: String)] = []
        for i in 0..<12 { many.append((time: 12 + 5 * Double(i), text: "line number \(i) uses different words altogether\(i)")) }
        many.append((time: 100.0, text: "golden thunder follows the quiet river"))
        let late = heard("golden thunder follows the quiet river", from: 105)
        XCTAssertNil(FirstLineListening.find(lines: many, heard: late))
    }

    func testChineseLinesAreMatchedByTheirCharacters() throws {
        let lines: [(time: Double, text: String)] = [(15, "月光洒落在安静的港口"), (21, "远方的灯塔还没有熄灭")]
        // Recognition hands in a few characters at a time.
        let words = [("月光", 18.0), ("洒落", 18.8), ("在安静", 19.6), ("的港口", 20.6)].map { CaptionWord(time: $0.1, text: $0.0) }
        let found = try XCTUnwrap(FirstLineListening.find(lines: lines, heard: words))
        XCTAssertEqual(found.offset, 3.0, accuracy: 0.7)
    }
}
