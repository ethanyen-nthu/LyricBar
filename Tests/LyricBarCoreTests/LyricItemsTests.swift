// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class LyricItemsTests: XCTestCase {
    private func lines(_ spec: [(Double, String)]) -> [LyricLine] {
        spec.enumerated().map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }

    func testLongGapBetweenLinesGetsANote() {
        let l = lines([(10, "I walk along the street tonight"), (40, "And the lights go down"), (46, "Slowly")])
        let items = LyricItems.make(lines: l, duration: 60, withBreaks: true)
        // intro note, line 0, note, line 1, line 2, (the last line is followed by 14 s: a note)
        XCTAssertEqual(items.map { $0.isNote }, [true, false, true, false, false, true])
        XCTAssertEqual(items[0].time, -1_000_000)
        XCTAssertEqual(items[2].line, nil)
        XCTAssertGreaterThan(items[2].time, 10)
        XCTAssertLessThan(items[2].time, 40)
        XCTAssertEqual(items[2].id, LyricItems.noteIDBase + 0)
        XCTAssertEqual(items[5].id, LyricItems.noteIDBase + 2)
    }

    func testNoNotesWithoutBreaksOrForShortGaps() {
        let l = lines([(2, "One"), (6, "Two"), (10, "Three")])
        XCTAssertEqual(LyricItems.make(lines: l, duration: 14, withBreaks: true).count, 3, "gaps of a few seconds are only a breath")
        let long = lines([(10, "One"), (60, "Two")])
        XCTAssertEqual(LyricItems.make(lines: long, duration: nil, withBreaks: false).map { $0.isNote }, [false, false], "estimated timing gets no worked-out notes")
    }

    func testBlankLinesAreNotesAndRunsMerge() {
        let l = lines([(0, "One"), (5, ""), (6, ""), (30, "Two")])
        let items = LyricItems.make(lines: l, duration: nil, withBreaks: true)
        XCTAssertEqual(items.map { $0.isNote }, [false, true, false])
        XCTAssertEqual(items[1].line, 1)
        XCTAssertEqual(items[1].id, 1)
    }

    func testNoteIsNotAddedBeforeABlankLine() {
        let l = lines([(0, "A short line"), (20, ""), (30, "Two")])
        let items = LyricItems.make(lines: l, duration: nil, withBreaks: true)
        XCTAssertEqual(items.map { $0.isNote }, [false, true, false], "the blank line is the note; no second one in front of it")
    }

    func testIndexFindsTheEntryBeingShown() {
        let l = lines([(10, "One"), (40, "Two")])
        let items = LyricItems.make(lines: l, duration: 80, withBreaks: true)
        // intro, One, note, Two, note
        XCTAssertEqual(LyricItems.index(in: items, at: 0), 0)
        XCTAssertEqual(LyricItems.index(in: items, at: 10), 1)
        XCTAssertEqual(LyricItems.index(in: items, at: 25), 2)
        XCTAssertEqual(LyricItems.index(in: items, at: 40), 3)
        XCTAssertEqual(LyricItems.index(in: items, at: 79), 4)
        XCTAssertNil(LyricItems.index(in: [], at: 3))
    }

    func testAnIntroThatIsShortHasNoNote() {
        let l = lines([(3, "One"), (8, "Two")])
        let items = LyricItems.make(lines: l, duration: 12, withBreaks: true)
        XCTAssertEqual(items.map { $0.isNote }, [false, false])
        XCTAssertNil(LyricItems.index(in: items, at: 1), "before the first line nothing has started")
    }

    func testBreakAfterTheLastLineNeedsTheSongLength() {
        let l = lines([(0, "One"), (10, "Two")])
        XCTAssertNil(LineProgress.breakAfter(index: 1, in: l))
        let outro = LineProgress.breakAfter(index: 1, in: l, duration: 30, minimum: 4)
        XCTAssertNotNil(outro)
        XCTAssertEqual(outro?.end, 30)
    }

    func testPairShowsNotesForBlankLines() {
        let pair = LinePair.make(texts: ["One", "Two", ""], current: 0, notes: true)
        XCTAssertEqual(pair?.right, "Two")
        let ahead = LinePair.make(texts: ["One", "", "Three"], current: 0, notes: true)
        XCTAssertEqual(ahead?.right, "\u{266A}")
        XCTAssertEqual(LinePair.make(texts: ["One", "", "Three"], current: 0)?.right, "")
    }
}
