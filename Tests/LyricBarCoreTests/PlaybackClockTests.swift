// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class PlaybackClockTests: XCTestCase {
    func testTimeText() {
        XCTAssertEqual(PlaybackClock.text(0), "0:00")
        XCTAssertEqual(PlaybackClock.text(7.4), "0:07")
        XCTAssertEqual(PlaybackClock.text(187), "3:07")
        XCTAssertEqual(PlaybackClock.text(3600 + 2 * 60 + 9), "1:02:09")
        XCTAssertEqual(PlaybackClock.text(-5), "0:00")
        XCTAssertEqual(PlaybackClock.text(.nan), "0:00")
        XCTAssertEqual(PlaybackClock.text(.infinity), "0:00")
    }

    func testFraction() {
        XCTAssertEqual(PlaybackClock.fraction(position: 50, duration: 200), 0.25, accuracy: 1e-9)
        XCTAssertEqual(PlaybackClock.fraction(position: 250, duration: 200), 1)
        XCTAssertEqual(PlaybackClock.fraction(position: -3, duration: 200), 0)
        XCTAssertEqual(PlaybackClock.fraction(position: 10, duration: 0), 0)
        XCTAssertEqual(PlaybackClock.fraction(position: .nan, duration: 200), 0)
    }

    func testTimeAtFractionStopsShortOfTheEnd() {
        XCTAssertEqual(PlaybackClock.time(atFraction: 0.5, duration: 200), 100, accuracy: 1e-9)
        XCTAssertEqual(PlaybackClock.time(atFraction: 1, duration: 200), 199.5, accuracy: 1e-9)
        XCTAssertEqual(PlaybackClock.time(atFraction: -1, duration: 200), 0)
        XCTAssertEqual(PlaybackClock.time(atFraction: 0.5, duration: 0), 0)
    }

    func testOffsetText() {
        XCTAssertEqual(PlaybackClock.offsetText(0), "0.0 s")
        XCTAssertEqual(PlaybackClock.offsetText(0.04), "0.0 s")
        XCTAssertEqual(PlaybackClock.offsetText(0.5), "+0.5 s")
        XCTAssertEqual(PlaybackClock.offsetText(-1), "-1.0 s")
        XCTAssertEqual(PlaybackClock.offsetText(5), "+5.0 s")
    }

    private func list() -> [TrackList.Entry] {
        [
            TrackList.Entry(start: 0, end: 200, text: "A"),
            TrackList.Entry(start: 200, end: 420, text: "B"),
            TrackList.Entry(start: 420, end: 600, text: "C"),
        ]
    }

    func testNextGoesToTheNextSongAndStopsAtTheLast() {
        XCTAssertEqual(TrackList.skipTarget(in: list(), current: 0, playedSeconds: 50, forward: true), 1)
        XCTAssertEqual(TrackList.skipTarget(in: list(), current: 1, playedSeconds: 5, forward: true), 2)
        XCTAssertNil(TrackList.skipTarget(in: list(), current: 2, playedSeconds: 5, forward: true))
    }

    func testBackRestartsASongThatIsWellUnderWayAndOtherwiseGoesBack() {
        XCTAssertEqual(TrackList.skipTarget(in: list(), current: 1, playedSeconds: 40, forward: false), 1)
        XCTAssertEqual(TrackList.skipTarget(in: list(), current: 1, playedSeconds: 1.5, forward: false), 0)
        // At the first song there is nowhere to go back to: it starts over.
        XCTAssertEqual(TrackList.skipTarget(in: list(), current: 0, playedSeconds: 1, forward: false), 0)
    }

    func testAnIndexOutsideTheListGoesNowhere() {
        XCTAssertNil(TrackList.skipTarget(in: list(), current: 7, playedSeconds: 1, forward: true))
        XCTAssertNil(TrackList.skipTarget(in: [], current: 0, playedSeconds: 1, forward: false))
    }

    func testThePlayedAndLeftTimesAlwaysAddUpToTheLength() {
        // Rounding each side on its own was a second short or long in about half of all moments.
        for duration in [287.0, 287.4, 287.6, 3.2, 3725.5] {
            let total = Int(duration.rounded())
            var position = 0.0
            while position <= duration {
                let c = PlaybackClock.counts(position: position, duration: duration)
                XCTAssertEqual(c.played + c.left, total, "\(position) of \(duration)")
                XCTAssertGreaterThanOrEqual(c.left, 0)
                position += 0.07
            }
        }
        let r = PlaybackClock.readout(position: 235.6, duration: 287.4)
        XCTAssertEqual(r.played, "3:55")
        XCTAssertEqual(r.left, "-0:52")
        XCTAssertEqual(PlaybackClock.readout(position: 12, duration: 0).left, "-:--")
        XCTAssertEqual(PlaybackClock.readout(position: 400, duration: 287).left, "-0:00")
        XCTAssertEqual(PlaybackClock.counts(position: .nan, duration: 200).played, 0)
    }

    func testASlowedVideoMovesLessSongPerSecondAndNonsenseRatesCountAsNormal() {
        XCTAssertEqual(PlaybackClock.advance(position: 10, elapsed: 4, rate: 1, duration: 200), 14, accuracy: 1e-9)
        XCTAssertEqual(PlaybackClock.advance(position: 10, elapsed: 4, rate: 0.75, duration: 200), 13, accuracy: 1e-9)
        XCTAssertEqual(PlaybackClock.advance(position: 10, elapsed: 4, rate: 1.5, duration: 200), 16, accuracy: 1e-9)
        // Never past the end, never backwards.
        XCTAssertEqual(PlaybackClock.advance(position: 198, elapsed: 10, rate: 1, duration: 200), 200, accuracy: 1e-9)
        XCTAssertEqual(PlaybackClock.advance(position: 10, elapsed: -3, rate: 1, duration: 200), 10, accuracy: 1e-9)
        // A rate that makes no sense is normal speed.
        XCTAssertEqual(PlaybackClock.advance(position: 10, elapsed: 4, rate: 0, duration: 200), 14, accuracy: 1e-9)
        XCTAssertEqual(PlaybackClock.advance(position: 10, elapsed: 4, rate: .nan, duration: 200), 14, accuracy: 1e-9)
        XCTAssertEqual(PlaybackClock.advance(position: 10, elapsed: 4, rate: 40, duration: 200), 14, accuracy: 1e-9)
        // An unknown length leaves it open-ended.
        XCTAssertEqual(PlaybackClock.advance(position: 10, elapsed: 4, rate: 1, duration: 0), 14, accuracy: 1e-9)
    }
}
