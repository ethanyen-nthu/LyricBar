// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class ShiftCheckTests: XCTestCase {
    /// A made-up song whose verses share many words, the way real ones do: the lines at 48 and 53 s nearly repeat the
    /// ones at 31 and 36 s.
    private let song: [(time: Double, text: String)] = [
        (31, "carry me slowly over the river"), (36, "carry me gently under the moon"), (42, "nobody hears the wind"),
        (48, "carry me slowly over the mountain"), (53, "carry me gently under the stars"), (60, "somebody left the light on"),
        (100, "lanterns drift along the harbor"), (150, "every window looks away"), (221, "carry me slowly home"),
    ]

    private func heard(_ text: String, at start: Double) -> [CaptionWord] {
        text.split(separator: " ").enumerated().map { CaptionWord(time: start + 0.4 * Double($0.offset), text: String($0.element)) }
    }

    func testLinesNeverLeaveTheSong() {
        let allowed = ShiftCheck.allowed(-12...12, lines: song, duration: 226)
        XCTAssertEqual(allowed.lowerBound, -12)
        XCTAssertEqual(allowed.upperBound, 5, accuracy: 0.01)
        // A long intro in a video leaves room for as much as the video is longer.
        XCTAssertEqual(ShiftCheck.allowed(-15...240, lines: song, duration: 300).upperBound, 79, accuracy: 0.01)
        // Lyrics that start at once cannot be early, and ones that already run past the end are hardly late.
        XCTAssertEqual(ShiftCheck.allowed(-12...12, lines: [(2, "a b"), (225, "c d")], duration: 226).lowerBound, -2, accuracy: 0.01)
        XCTAssertEqual(ShiftCheck.allowed(-12...12, lines: song, duration: 215).upperBound, 1.5, accuracy: 0.01)
        // Nothing is known about the length.
        XCTAssertEqual(ShiftCheck.allowed(-12...12, lines: song, duration: 0), -12...12)
    }

    /// The report behind this: "Hold Me Down" was moved 17 seconds late because its second verse sounds like the first.
    func testTheSecondVerseIsNotTakenForTheFirst() {
        // Only the fourth and fifth line were made out, and not whole.
        let words = heard("carry me slowly over", at: 48.1) + heard("carry me gently under", at: 53.1)
        for range in [-15.0...240, ShiftCheck.allowed(-12...12, lines: song, duration: 226)] {
            let found = FirstLineListening.find(lines: song, heard: words, range: range)
            XCTAssertLessThan(abs(found?.offset ?? 0), 1.5, "it hears the second verse, where the lyrics have it")
        }
        XCTAssertFalse(ShiftCheck.believable(17, lines: song, heard: words))
    }

    func testARealShiftIsStillBelieved() throws {
        let words = heard(song[0].text, at: 35) + heard(song[1].text, at: 40) + heard(song[2].text, at: 46)
        XCTAssertTrue(ShiftCheck.believable(4, lines: song, heard: words))
        let found = try XCTUnwrap(FirstLineListening.find(lines: song, heard: words, range: -12...12))
        XCTAssertEqual(found.offset, 4, accuracy: 0.6)
    }

    func testHintsAreTheWordsThatSayWhere() {
        let hints = AudioListening.hints(from: song.map(\.text), limit: 6)
        XCTAssertEqual(hints.count, 6)
        XCTAssertTrue(hints.contains("lanterns"))
        XCTAssertFalse(hints.contains("carry"), "it is in five lines")
    }
}

final class HeadphoneTuningTests: XCTestCase {
    func testEveryTuningIsATenBandCurveWithinReason() {
        XCTAssertEqual(Set(HeadphoneTuning.all.map(\.name)).count, HeadphoneTuning.all.count)
        for tuning in HeadphoneTuning.all {
            XCTAssertEqual(tuning.gains.count, AudioEffectSettings.bandCount, tuning.name)
            XCTAssertTrue(tuning.gains.allSatisfy { abs($0) <= 6 }, tuning.name)
            XCTAssertEqual(HeadphoneTuning.matching(tuning.gains)?.name, tuning.name)
        }
        XCTAssertNil(HeadphoneTuning.matching(EQPreset.flat.gains))
    }

    func testTheDeviceNameSuggestsAModel() {
        XCTAssertEqual(HeadphoneTuning.suggestion(for: "AirPods Pro - Find My")?.name, "AirPods Pro 2")
        XCTAssertEqual(HeadphoneTuning.suggestion(for: "Someone\u{2019}s AirPods Max")?.name, "AirPods Max")
        XCTAssertEqual(HeadphoneTuning.suggestion(for: "WH-1000XM5")?.name, "Sony WH-1000XM5")
        XCTAssertNil(HeadphoneTuning.suggestion(for: "MacBook Pro Speakers"))
    }
}

final class EarlyLinesTests: XCTestCase {
    private struct Lines: LyricsSource {
        let record: LRCLIBRecord
        func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { record }
        func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] { [] }
    }

    private struct Slow: FallbackLyricsSource {
        let name = "By hand"
        var givesWordTiming: Bool { true }
        let record: LRCLIBRecord?
        func find(_ query: TrackQuery) async -> LRCLIBRecord? {
            try? await Task.sleep(nanoseconds: 300_000_000)
            return record
        }
    }

    private actor Seen { var ids: [Int] = []; func add(_ id: Int) { ids.append(id) } }

    private func copy(_ id: Int) -> LRCLIBRecord {
        LRCLIBRecord(id: id, trackName: "Song", artistName: "Band", albumName: nil, duration: 200, instrumental: false, plainLyrics: nil,
                     syncedLyrics: "[00:10.00]paper boats\n[00:15.00]on the river\n[00:20.00]going home")
    }

    private let query = TrackQuery(title: "Song", artist: "Band", album: "", duration: 200)

    func testTheLinesAreShownBeforeTheSlowSourceAnswers() async throws {
        let seen = Seen()
        let result = try await LyricsProvider(client: Lines(record: copy(7))).lookup(query, first: Slow(record: copy(9)), early: { await seen.add($0.id) })
        let ids = await seen.ids
        XCTAssertEqual(ids, [7])
        XCTAssertEqual(result.record?.id, 9, "timed by hand still wins")
    }

    func testLinesTimedToAnotherLengthAreNotShownEarly() async throws {
        let seen = Seen()
        var longer = query
        longer.duration = 230
        _ = try await LyricsProvider(client: Lines(record: copy(7))).lookup(longer, first: Slow(record: nil), early: { await seen.add($0.id) })
        let ids = await seen.ids
        XCTAssertEqual(ids, [])
    }
}
