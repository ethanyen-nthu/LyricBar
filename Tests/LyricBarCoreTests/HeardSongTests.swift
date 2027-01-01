// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class HeardSongTests: XCTestCase {
    // Made up for this test.
    private let ferry = [
        "The harbor lights are turning green", "We leave the city far behind", "You hold the paper map between", "The places we will never find",
        "Night ferry carry me over the water", "Night ferry don't you slow down", "Somebody's waiting a little bit further", "Out on the edge of the town",
        "The engine hums a lullaby", "The captain counts the passing stars", "We trade our secrets with the sky", "And leave the worry in the cars",
        "Night ferry carry me over the water", "Night ferry don't you slow down", "Somebody's waiting a little bit further", "Out on the edge of the town",
    ]
    private let other = [
        "Monday morning coffee on the stove", "Rain is writing letters on the glass", "I keep a list of everything I owe", "And wait for all the traffic jams to pass",
        "Give me one more quiet day", "Give me one more quiet day", "Nothing on the calendar to say", "Give me one more quiet day",
    ]

    private func lrc(_ lines: [String], every: Double = 5) -> String {
        lines.enumerated().map { String(format: "[%02d:%05.2f]", Int(Double($0.offset) * every) / 60, (Double($0.offset) * every).truncatingRemainder(dividingBy: 60)) + $0.element }.joined(separator: "\n")
    }
    private func record(_ id: Int, _ name: String, _ lines: [String], timed: Bool = true) -> LRCLIBRecord {
        LRCLIBRecord(id: id, trackName: name, artistName: "Lantern Hours", duration: Double(lines.count) * 5 + 20, plainLyrics: lines.joined(separator: "\n"), syncedLyrics: timed ? lrc(lines) : nil)
    }
    /// What a poor ear makes of the song: every `missing`th word is another one.
    private func heard(_ lines: [String], from start: Double, missing: Int) -> [CaptionWord] {
        var out: [CaptionWord] = [], n = 0
        for (i, line) in lines.enumerated() {
            for (k, word) in line.split(separator: " ").enumerated() {
                n += 1
                out.append(CaptionWord(time: start + Double(i) * 5 + Double(k) * 0.45, text: n % missing == 0 ? "blur\(n)" : String(word)))
            }
        }
        return out
    }

    func testFindsTheSongByItsWords() throws {
        var search = HeardSongSearch(artist: "Lantern Hours")
        search.add([record(1, "Quiet Day", other), record(2, "Night Ferry", ferry)])
        let found = try XCTUnwrap(search.found(in: heard(ferry, from: 1_312, missing: 6)))
        XCTAssertEqual(found.record.id, 2)
        XCTAssertEqual(try XCTUnwrap(found.match.shift), 1_312, accuracy: 1)
    }

    func testAnotherSongIsNotBelieved() {
        var search = HeardSongSearch()
        search.add([record(1, "Quiet Day", other)])
        XCTAssertNil(search.found(in: heard(ferry, from: 0, missing: 6)))
        // Words of every song, in an order of their own.
        let common = Array(repeating: "I love you and you know that I want to be with you", count: 8)
        search.add([record(3, "Love", ["I love you and you know", "That I want to be", "With you"] + other)])
        XCTAssertNil(search.found(in: heard(ferry + common, from: 0, missing: 50)))
    }

    func testTextOnlyIsFoundWithoutAPlace() throws {
        var search = HeardSongSearch()
        search.add([record(2, "Night Ferry", ferry, timed: false)])
        let found = try XCTUnwrap(search.found(in: heard(ferry, from: 30, missing: 7)))
        XCTAssertNil(found.match.shift)
    }

    func testAsksForWhatIsSungAgainAndAgain() {
        XCTAssertTrue(HeardSong.titles(heard(ferry, from: 0, missing: 9)).contains { $0.hasPrefix("night ferry") })
        XCTAssertTrue(HeardSong.titles(heard(ferry, from: 0, missing: 9)).count <= 8)
        // Every question once, and never more than are good manners.
        var search = HeardSongSearch(names: ["Mix 2026"], artist: "Lantern Hours"), asked: [HeardSongSearch.Question] = []
        for _ in 0..<20 { asked += search.next(after: heard(ferry, from: 0, missing: 9)) }
        XCTAssertEqual(Set(asked).count, asked.count)
        XCTAssertLessThanOrEqual(asked.count, HeardSongSearch.mostQuestions)
        XCTAssertTrue(asked.contains(.init(artist: "Lantern Hours")))
        XCTAssertTrue(asked.contains { $0.title?.hasPrefix("night ferry") == true })
    }

    func testOldWordsAreLeftOut() {
        var search = HeardSongSearch()
        search.add([record(2, "Night Ferry", ferry)])
        let later = heard(["la la la"] + Array(repeating: "something else entirely is going on here", count: 3), from: 900, missing: 50)
        XCTAssertNotNil(search.found(in: heard(ferry, from: 0, missing: 6)))
        XCTAssertNil(search.found(in: heard(ferry, from: 0, missing: 6) + later))
    }

    func testMovedLyrics() {
        let moved = record(2, "Night Ferry", Array(ferry.prefix(3))).moved(by: -4)
        XCTAssertEqual(LRC.parse(moved.syncedLyrics ?? "").map(\.time), [0, 1, 6])
        XCTAssertEqual(LRC.parse(record(2, "x", Array(ferry.prefix(2))).moved(by: 61.5).syncedLyrics ?? "").map(\.time), [61.5, 66.5])
    }

    func testSongsOfALongVideo() throws {
        let one = try XCTUnwrap(HeardSpan.of(record(2, "Night Ferry", ferry), shift: 600, videoLength: 3_300))
        XCTAssertEqual(one.start, 600); XCTAssertEqual(one.end, 700)
        var spans = HeardSpan.adding(one, to: [])
        spans = HeardSpan.adding(HeardSpan(start: 680, end: 900, title: "B", artist: ""), to: spans)
        XCTAssertEqual(spans.map(\.end), [680, 900])
        // What a song gives up of its start moves neither its name nor its lyrics.
        let cut = HeardSpan.adding(HeardSpan(start: 500, end: 650, title: "A", artist: ""), to: [one])
        XCTAssertEqual(cut.last?.start, 650); XCTAssertEqual(cut.last?.origin, 600); XCTAssertEqual(cut.last?.key, one.key)
        // The same one again, a second later: it takes its place.
        spans = HeardSpan.adding(HeardSpan(start: 682, end: 901, title: "B", artist: ""), to: spans)
        XCTAssertEqual(spans.count, 2)
        XCTAssertEqual(HeardSpan.at(690, in: spans)?.title, "B")
        XCTAssertNil(HeardSpan.at(1_000, in: spans))
        XCTAssertNil(HeardSpan.of(record(4, "Short", Array(ferry.prefix(2))), shift: 3_290, videoLength: 3_300))
    }
}

extension HeardSongTests {
    func testTheSongsOfASinger() {
        let data = Data(#"{"results":[{"trackName":"Night Ferry","artistName":"Lantern Hours"},{"trackName":"Night Ferry (Live)","artistName":"Lantern Hours"},{"trackName":"Paper Moon","artistName":"Somebody Else"},{"trackName":"Quiet Day","artistName":"Lantern Hours & Friends"}]}"#.utf8)
        XCTAssertEqual(AppleSongNames.songs(from: data, by: "Lantern Hours"), ["Night Ferry", "Quiet Day"])
        XCTAssertEqual(AppleSongNames.songs(from: Data("no".utf8), by: "x"), [])
    }

    func testASingerInTheTitleOfALongVideo() {
        func first(_ title: String) -> String? { AppleSongNames.possibleSingers(in: title).first }
        XCTAssertEqual(first("Lantern Hours Greatest Hits 2026 | 2 Hours Full Album"), "Lantern Hours")
        XCTAssertEqual(first("【無廣告】燈塔時光 精選 20 首 經典歌曲"), "燈塔時光")
        XCTAssertEqual(AppleSongNames.possibleSingers(in: "燈塔時光 Lantern Hours 好聽的歌曲合集"), ["燈塔時光", "Lantern Hours"])
        XCTAssertEqual(AppleSongNames.possibleSingers(in: "Top 100 Songs 2026 Playlist"), [])
        XCTAssertLessThanOrEqual(AppleSongNames.possibleSingers(in: "a b - cd - ef - gh - ij - kl - mn - op").count, 5)
    }

    func testTheLyricsSavedLastComeOnceForEachSong() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = LyricsCache(directory: folder)
        cache.save(LRCLIBRecord(id: 1, trackName: "Night Ferry", syncedLyrics: "[00:01.00]a"), key: "one")
        cache.save(LRCLIBRecord(id: 1, trackName: "Night Ferry", syncedLyrics: "[00:01.00]a"), key: "timing-checked-one")
        cache.save(LRCLIBRecord(id: 2, trackName: "Words only", plainLyrics: "a"), key: "two")
        cache.saveMiss(key: "three")
        XCTAssertEqual(cache.recent(limit: 10).map(\.id), [1])
    }
}
