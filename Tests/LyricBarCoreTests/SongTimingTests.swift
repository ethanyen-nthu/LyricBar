// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class SongTimingTests: XCTestCase {
    /// Made-up lines at uneven moments with pauses of different lengths, sixteen to a part.
    private let lines: [LyricLine] = {
        let words = ["paper boats are leaving now", "seven lanterns on the hill", "nobody told the river", "carry all my letters home", "winter kitchens smell of rain"]
        var time = 9.0
        return (0..<34).map { i in
            defer { time += [3.6, 4.4, 5.1, 3.9, 7.3, 4.2, 11.7][i % 7] + Double(i * i % 5) * 0.37 }
            return LyricLine(id: i, time: time, text: words[i % 5])
        }
    }()

    private func pairs(_ lines: [LyricLine]) -> [(time: Double, text: String)] { lines.map { (time: $0.time, text: $0.text) } }

    /// What would be heard if these were the real times.
    private func heard(_ lines: [LyricLine], steps: Int) -> [Double] {
        Array((SingingFinder.template(pairs(lines)) + [Double](repeating: 0.08, count: steps)).prefix(steps))
    }

    func testTheFingerprintGoesByTheTimes() {
        let same = lines.map { LyricLine(id: $0.id, time: $0.time + 0.01, text: "other words") }
        let other = lines.map { LyricLine(id: $0.id, time: $0.time + 0.3, text: $0.text) }
        XCTAssertEqual(SongTiming.fingerprint(of: [LyricLine(id: 0, time: 1.02, text: "a")]), SongTiming.fingerprint(of: [LyricLine(id: 0, time: 1.04, text: "b")]))
        XCTAssertNotEqual(SongTiming.fingerprint(of: lines), SongTiming.fingerprint(of: other))
        XCTAssertNotEqual(SongTiming.fingerprint(of: lines), SongTiming.fingerprint(of: Array(lines.dropLast())))
        XCTAssertEqual(same.count, lines.count)
    }

    func testRepairingMovesAndSkipsLinesAndTheirWords() {
        let words = [LyricWord(time: 20, text: "two "), LyricWord(time: 21, text: "words")]
        let plain = [10.0, 20, 30, 40, 50].enumerated().map { LyricLine(id: $0.offset, time: $0.element, text: "line \($0.offset)", words: $0.offset == 1 ? words : []) }
        let timing = SongTiming(fingerprint: SongTiming.fingerprint(of: plain), shift: 1, sureness: 1, part: .init(skipFrom: 2, resume: 3, later: -9), moves: [1: 0.5])
        let out = timing.repaired(plain)
        XCTAssertEqual(out.map(\.time), [10, 20.5, 31, 41])
        XCTAssertEqual(out.map(\.text), ["line 0", "line 1", "line 3", "line 4"])
        XCTAssertEqual(out.map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(out[1].words.map(\.time), [20.5, 21.5])
        // Another copy of the lyrics is left alone.
        XCTAssertEqual(timing.repaired(Array(plain.dropLast())).count, 4)
        XCTAssertEqual(timing.repaired(Array(plain.dropLast()))[1].time, 20)
    }

    func testItSurvivesBeingSaved() throws {
        let timing = SongTiming(fingerprint: "a", shift: -1.5, sureness: 0.98, part: .init(skipFrom: 3, resume: 5, later: 4), moves: [2: 0.6, 9: -0.5])
        let back = try JSONDecoder().decode([String: SongTiming].self, from: JSONEncoder().encode(["x": timing]))
        XCTAssertEqual(back["x"], timing)
    }

    func testAPartCutOutIsFoundAndPutRight() throws {
        let steps = 25 * 200
        let cut = lines[16].time - 1
        // Six seconds are missing after the sixteenth line; the line that was in them is never sung.
        let real = lines.filter { $0.time < cut }.map { $0 } + lines.filter { $0.time >= cut + 6 }.map { LyricLine(id: $0.id, time: $0.time - 6, text: $0.text) }
        let all = [Bool](repeating: true, count: steps)
        let timing = try XCTUnwrap(SingingFinder.timing(for: lines, answer: nil, range: -12...12, chances: heard(real, steps: steps), heard: all))
        XCTAssertEqual(try XCTUnwrap(timing.part).later, -6, accuracy: 0.1)
        let shown = timing.repaired(lines)
        for line in real where abs(line.time - cut) > 6 {
            XCTAssertTrue(shown.contains { abs($0.time + timing.shift - line.time) < 0.2 && $0.text == line.text }, "\(line.time)")
        }
    }

    func testAWholeSongIsLeftWhole() throws {
        let steps = 25 * 200
        let all = [Bool](repeating: true, count: steps)
        let chances = heard(lines, steps: steps)
        let answer = try XCTUnwrap(SingingFinder.match(chances: chances, heard: all, template: SingingFinder.template(pairs(lines)), range: -9...12))
        let timing = try XCTUnwrap(SingingFinder.timing(for: lines, answer: answer, range: -9...12, chances: chances, heard: all))
        XCTAssertNil(timing.part)
        XCTAssertEqual(timing.shift, 0)
        XCTAssertEqual(timing.moves, [:])
    }

    func testALineThatStrayedIsPutBackOnlyAfterAPause() {
        // Singing starts at 10 s and at 20 s, plainly, after silence.
        var chances = [Double](repeating: 0.05, count: 25 * 40)
        for i in 250..<350 { chances[i] = 0.95 }
        for i in 500..<700 { chances[i] = 0.95 }
        let all = [Bool](repeating: true, count: chances.count)
        let moved = SingingFinder.strayLines([10.1, 19.1, 23.0], chances: chances, heard: all)
        XCTAssertEqual(moved.map(\.0), [1], "the first is right, and nothing starts near the third")
        XCTAssertEqual(moved[0].1, 0.9, accuracy: 0.05)
        // Two starts close together: it could be either.
        for i in 445..<460 { chances[i] = 0.95 }
        XCTAssertEqual(SingingFinder.strayLines([10.1, 18.8, 23.0], chances: chances, heard: all).count, 0)
    }
}
