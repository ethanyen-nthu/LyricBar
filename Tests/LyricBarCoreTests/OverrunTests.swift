// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// LRCLIB holds many uploads of one long version's lyrics filed under the lengths of shorter cuts. They agree with
/// each other, so a vote between copies picks them; their own lines running past the length they list gives them away.
final class OverrunTests: XCTestCase {
    private let query = TrackQuery(title: "Song", artist: "Artist", album: "", duration: 226)

    /// `count` lines, `gap` seconds apart from `start`. The words are made up.
    private func lrc(start: Double, gap: Double, count: Int = 12) -> String {
        (0..<count).map { i in
            let t = start + Double(i) * gap
            return String(format: "[%02d:%05.2f]made up line number %d", Int(t) / 60, t.truncatingRemainder(dividingBy: 60), i)
        }.joined(separator: "\n")
    }

    private func record(_ id: Int, length: Double?, start: Double, gap: Double) -> LRCLIBRecord {
        LRCLIBRecord(id: id, trackName: "Song", artistName: "Artist", albumName: nil, duration: length,
                     instrumental: false, plainLyrics: nil, syncedLyrics: lrc(start: start, gap: gap))
    }

    /// Fits a 224 s song: lines from 10 s to 197 s.
    private var honest: LRCLIBRecord { record(1, length: 224, start: 10, gap: 17) }
    /// Timed for a recording about 300 s long (lines to 276 s), filed under the lengths of shorter cuts.
    private func long(_ id: Int, _ length: Double?) -> LRCLIBRecord { record(id, length: length, start: 12, gap: 24) }

    func testACopyWhoseLinesRunFarPastItsLengthIsSpotted() {
        XCTAssertTrue(long(2, 225).runsPastItsLength)
        XCTAssertEqual(long(2, 225).overrun, 276 - 225, accuracy: 0.01)
        XCTAssertFalse(honest.runsPastItsLength)
    }

    func testAClosingLineAFewSecondsPastTheEndIsNotAnOverrun() {
        let tail = LRCLIBRecord(id: 3, trackName: "Song", artistName: "Artist", duration: 200,
                                syncedLyrics: "[00:10.00]one\n[01:00.00]two\n[03:24.00]closing credit")
        XCTAssertFalse(tail.runsPastItsLength)
    }

    func testACopyWithNoLengthOrNoTimedLinesIsNeverCalledAnOverrun() {
        XCTAssertFalse(long(4, nil).runsPastItsLength)
        let untimed = LRCLIBRecord(id: 5, trackName: "Song", artistName: "Artist", duration: 100, plainLyrics: "just words")
        XCTAssertFalse(untimed.runsPastItsLength)
        XCTAssertEqual(untimed.overrun, 0)
    }

    func testRunsPastAnyLength() {
        let copy = long(6, nil)           // last line at 276 s
        XCTAssertTrue(copy.runsPast(226))
        XCTAssertFalse(copy.runsPast(300))
        XCTAssertFalse(copy.runsPast(0))
    }

    func testTheCheckLeavesTheOthersAlone() {
        let all = [honest, long(2, 225), long(3, 304)]
        XCTAssertEqual(all.withoutOverruns.map(\.id), [1, 3])
    }

    func testACopyWithNoLengthThatRunsPastTheSongIsNotPicked() {
        XCTAssertNil(LyricsProvider.pickBest([long(7, nil)], for: query))
        XCTAssertEqual(LyricsProvider.pickBest([record(8, length: nil, start: 10, gap: 17)], for: query)?.id, 8)
    }

    private struct Stub: LyricsSource {
        var getResult: LRCLIBRecord?
        var searchResult: [LRCLIBRecord]
        func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { getResult }
        func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] { searchResult }
    }

    func testManyOverrunningCopiesDoNotOutvoteTheOneThatFits() async throws {
        let bad = [long(2, 224), long(3, 225), long(4, 224), long(5, 233), long(6, 225), long(7, 224), long(8, 235)]
        let result = try await LyricsProvider(client: Stub(getResult: honest, searchResult: [honest] + bad)).lookup(query)
        XCTAssertEqual(result.record?.id, 1)
        XCTAssertTrue(result.trace.contains { $0.contains("ignored") })
    }

    func testAnOverrunningCopyFromTheExactLookupGivesWayToAFittingOne() async throws {
        let result = try await LyricsProvider(client: Stub(getResult: long(2, 225), searchResult: [long(2, 225), honest])).lookup(query)
        XCTAssertEqual(result.record?.id, 1)
        XCTAssertTrue(result.trace.contains { $0.contains("ignored #2") })
    }

    func testWhenNoCopyFitsNothingOverrunningIsUsed() async throws {
        let bad = [long(2, 224), long(3, 225), long(4, 224)]
        let result = try await LyricsProvider(client: Stub(getResult: long(2, 224), searchResult: bad)).lookup(query)
        XCTAssertNil(result.record?.syncedLyrics)
    }

    // MARK: Listening at another speed

    func testWordsHeardAtAnotherSpeedAreTimedInSongSeconds() {
        var heard = ListenedWords()
        // Ten seconds of sound from 100 s into a song playing at 0.9x covers nine seconds of song.
        heard.add(start: 100, length: 10, rate: 0.9, segments: [(time: 5, text: "hello")])
        XCTAssertEqual(heard.words.first?.time ?? 0, 104.5, accuracy: 0.001)
        XCTAssertEqual(heard.seconds, 9, accuracy: 0.001)
    }

    func testWordsHeardAtNormalSpeedAreUnchanged() {
        var heard = ListenedWords()
        heard.add(start: 100, length: 10, segments: [(time: 5, text: "hello")])
        XCTAssertEqual(heard.words.first?.time ?? 0, 105, accuracy: 0.001)
        XCTAssertEqual(heard.seconds, 10, accuracy: 0.001)
    }
}
