// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class StageLayoutTests: XCTestCase {
    func testANewLayoutLeavesEveryPartWhereItsLookPutsIt() {
        let layout = StageLayout()
        XCTAssertTrue(layout.isDefault)
        for part in StagePart.allCases { XCTAssertTrue(layout[part].isStill, part.rawValue) }
    }

    func testDraggingMovesOnePartByAFractionOfTheScreen() {
        let layout = StageLayout().moved(.cover, dx: 0.4, dy: -0.1)
        XCTAssertEqual(layout.cover.dx, 0.4, accuracy: 1e-9)
        XCTAssertEqual(layout.cover.dy, -0.1, accuracy: 1e-9)
        XCTAssertTrue(layout.lyrics.isStill)
        XCTAssertFalse(layout.isDefault)
        // The same drag, begun from where the first one ended, adds up.
        let again = layout.moved(.cover, dx: 0.1, dy: 0)
        XCTAssertEqual(again.cover.dx, 0.5, accuracy: 1e-9)
    }

    func testAPartCannotBeDraggedOffTheScreen() {
        let far = StageLayout().moved(.lyrics, dx: 5, dy: -5)
        XCTAssertEqual(far.lyrics.dx, StageOffset.reach, accuracy: 1e-9)
        XCTAssertEqual(far.lyrics.dy, -StageOffset.reach, accuracy: 1e-9)
    }

    func testSizeIsHeldToWhatLooksRight() {
        var layout = StageLayout()
        layout[.cover] = StageOffset(dx: 0, dy: 0, scale: 9)
        XCTAssertEqual(layout.cover.scale, 2.0)
        layout[.cover] = StageOffset(dx: 0, dy: 0, scale: 0.01)
        XCTAssertEqual(layout.cover.scale, 0.5)
    }

    func testADamagedSettingIsMadeHarmless() throws {
        let json = #"{"lyrics":{"dx":1e9,"dy":0,"scale":1},"cover":{"dx":0,"dy":0,"scale":0}}"#
        var decoded = try JSONDecoder().decode(StageLayout.self, from: Data(json.utf8))
        decoded = decoded.clamped()
        XCTAssertEqual(decoded.lyrics.dx, StageOffset.reach)
        XCTAssertEqual(decoded.cover.scale, 0.5)
        XCTAssertTrue(decoded.info.isStill)
        let nan = StageOffset(dx: .nan, dy: .infinity, scale: .nan).clamped()
        XCTAssertEqual(nan, .still)
    }

    func testItSurvivesBeingSavedAndRead() throws {
        var layout = StageLayout()
        layout[.times] = StageOffset(dx: -0.2, dy: -0.4, scale: 1.3)
        let data = try JSONEncoder().encode(layout)
        XCTAssertEqual(try JSONDecoder().decode(StageLayout.self, from: data), layout)
    }

    func testOverlapIsTold() {
        XCTAssertTrue(StageLayout.overlap((0.5, 0.5, 0.4, 0.4), (0.6, 0.5, 0.4, 0.4)))
        XCTAssertFalse(StageLayout.overlap((0.2, 0.5, 0.2, 0.2), (0.8, 0.5, 0.2, 0.2)))
    }

    func testALayoutSavedBeforeTheBarsExistedStillLoads() throws {
        let old = #"{"lyrics":{"dx":-0.2,"dy":0,"scale":1},"cover":{"dx":0.4,"dy":0,"scale":1}}"#
        let layout = try JSONDecoder().decode(StageLayout.self, from: Data(old.utf8))
        XCTAssertEqual(layout.lyrics.dx, -0.2, accuracy: 1e-9)
        XCTAssertTrue(layout.bars.isStill)
        // And the bars can be dragged like any other part.
        let moved = layout.moved(.bars, dx: 0.1, dy: -0.2)
        XCTAssertEqual(moved.bars.dy, -0.2, accuracy: 1e-9)
    }
}
