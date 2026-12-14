// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class LockBlockLayoutTests: XCTestCase {
    func testANewBlockIsLaidOutAsItAlwaysWas() {
        let layout = LockBlockLayout()
        XCTAssertTrue(layout.isDefault)
        for part in LockBlockPart.allCases { XCTAssertTrue(layout[part].isStill, part.rawValue) }
    }

    func testDraggingMovesOnePart() {
        let layout = LockBlockLayout().moved(.cover, dx: 0.4, dy: -0.1)
        XCTAssertEqual(layout.cover.dx, 0.4, accuracy: 1e-9)
        XCTAssertTrue(layout.lines.isStill)
        XCTAssertFalse(layout.isDefault)
        XCTAssertEqual(layout.moved(.cover, dx: 0.1, dy: 0).cover.dx, 0.5, accuracy: 1e-9)
    }

    func testAPartCannotBeLostBeyondTheBlock() {
        let far = LockBlockLayout().moved(.song, dx: 9, dy: -9)
        XCTAssertEqual(far.song.dx, StageOffset.reach, accuracy: 1e-9)
        XCTAssertEqual(far.song.dy, -StageOffset.reach, accuracy: 1e-9)
    }

    func testRoundTripAndDamagedSettings() throws {
        var layout = LockBlockLayout()
        layout[.footer] = StageOffset(dx: 0.2, dy: 0.3, scale: 1.5)
        let back = try JSONDecoder().decode(LockBlockLayout.self, from: JSONEncoder().encode(layout))
        XCTAssertEqual(back, layout)

        let damaged = #"{"cover":{"dx":99,"dy":-99,"scale":50},"lines":{"dx":0.1}}"#
        let read = try JSONDecoder().decode(LockBlockLayout.self, from: Data(damaged.utf8))
        XCTAssertEqual(read.cover.dx, StageOffset.reach, accuracy: 1e-9)
        XCTAssertEqual(read.cover.scale, StageOffset.scaleRange.upperBound, accuracy: 1e-9)
        XCTAssertEqual(read.lines.dx, 0.1, accuracy: 1e-9)
        XCTAssertEqual(read.lines.scale, 1, accuracy: 1e-9)
        XCTAssertTrue(read.footer.isStill)

        let empty = try JSONDecoder().decode(LockBlockLayout.self, from: Data("{}".utf8))
        XCTAssertTrue(empty.isDefault)
    }
}
