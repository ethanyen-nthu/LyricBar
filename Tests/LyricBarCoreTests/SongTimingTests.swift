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

    func testHeardWordsGoWhereTheyWereHeardAndAChorusKeepsItsPace() {
        let texts = ["one two three", "paper boats", "one two three", "alone", "by hand"]
        let hand = [LyricWord(time: 50, text: "by "), LyricWord(time: 50.7, text: "hand")]
        let plain = zip([10.0, 20, 30, 40, 50], texts).enumerated().map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1, words: $0.offset == 4 ? hand : []) }
        // The song runs two seconds later than the lyrics, and the first line half a second more.
        let timing = SongTiming(fingerprint: SongTiming.fingerprint(of: plain), shift: 2, sureness: 1, words: [0: [12.5, 13, 14.25], 3: [41.5], 4: [52.1, 52.8]])
        let out = timing.repaired(plain, shownLater: 2)
        XCTAssertEqual(out.map(\.time), [10.5, 20, 30, 39.5, 50])
        XCTAssertEqual(out[0].words.map(\.time), [10.5, 11, 12.25])
        XCTAssertEqual(out[0].words.map(\.text).joined(), "one two three")
        XCTAssertEqual(out[1].words.count, 2, "as long as the first line, so sung in its rhythm")
        XCTAssertTrue(out[3].words.isEmpty)
        XCTAssertEqual(out[2].words.map(\.time), [30, 30.5, 31.75], "the same line later on")
        XCTAssertEqual(out[4].words, hand)
        XCTAssertEqual(timing.share(of: plain), 0.6, accuracy: 0.001)
        // Word times of another recording give way to what was heard.
        var other = timing
        other.words?[4] = [53.5, 55]
        XCTAssertEqual(other.repaired(plain, shownLater: 2)[4].words.map(\.time), [51.5, 53])
        // Syllables of their own are compared where the words begin.
        let cut = LyricLine(id: 0, time: 10, text: "paper boats", words: [LyricWord(time: 10, text: "pa"), LyricWord(time: 10.4, text: "per "), LyricWord(time: 11, text: "boats")])
        XCTAssertTrue(SongTiming.agrees(cut, ["paper ", "boats"], heard: [10.1, 11.2], shownLater: 0))
        XCTAssertFalse(SongTiming.agrees(cut, ["paper ", "boats"], heard: [10.9, 12], shownLater: 0))
    }

    func testALineIsSungInTheRhythmOfTheOnesLikeIt() throws {
        let texts = ["paper boats go home", "silver birds fly low", "paper trains run late", "and nobody ever remembers what the harbour said"]
        let plain = texts.enumerated().map { LyricLine(id: $0.offset, time: Double($0.offset) * 4, text: $0.element) }
        // Both heard lines hold their second word.
        let learned = WordPace.learned(plain, heard: [0: [0.1, 0.5, 2.1, 2.5], 1: [4, 4.4, 6, 6.4]])
        let row = try XCTUnwrap(learned[2])
        XCTAssertEqual(row.count, 4)
        XCTAssertEqual(row[1], 0.4, accuracy: 0.25)
        XCTAssertEqual(row[2], 2, accuracy: 0.35)
        XCTAssertNil(learned[3], "nothing like it was heard")
        XCTAssertNil(learned[0])
        XCTAssertTrue(WordPace.learned(plain, heard: [:]).isEmpty)
        XCTAssertTrue(row.elementsEqual(row.sorted()))
    }

    func testLinesNobodySingsAreLeftOut() throws {
        let lines = (0..<6).map { LyricLine(id: $0, time: Double($0) * 10, text: "Made up line \($0)") }
        var timing = SongTiming(fingerprint: SongTiming.fingerprint(of: lines), shift: 0, sureness: 1)
        XCTAssertFalse(timing.changesLines)
        timing.absent = [2, 3]
        let back = try JSONDecoder().decode(SongTiming.self, from: JSONEncoder().encode(timing))
        XCTAssertEqual(back.repaired(lines).map(\.text), [0, 1, 4, 5].map { "Made up line \($0)" })
        XCTAssertEqual(back.repaired(lines).map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(SongTiming.expected(lines, timing: back, shownLater: 1).map { $0 == nil }, [false, false, true, true, false, false])
    }

    func testWhereEveryLineShouldBeSung() {
        let plain = [10.0, 20, 30].enumerated().map { LyricLine(id: $0.offset, time: $0.element, text: "line") }
        let timing = SongTiming(fingerprint: SongTiming.fingerprint(of: plain), shift: 1, sureness: 1, part: .init(skipFrom: 1, resume: 2, later: -5), moves: [0: 0.5])
        XCTAssertEqual(SongTiming.expected(plain, timing: timing, shownLater: 1), [11.5, nil, 26])
        XCTAssertEqual(SongTiming.expected(plain, timing: nil, shownLater: 3), [13, 23, 33])
        let heard = Dictionary(uniqueKeysWithValues: (0..<10).map { ($0, WordEar.Line(starts: [Double($0) * 5 + 0.4], score: -2)) })
        XCTAssertEqual(HeardWords.shift(heard, expected: (0..<10).map { Double($0) * 5 }) ?? 0, 0.4, accuracy: 0.001)
        XCTAssertNil(HeardWords.shift(heard, expected: (0..<10).map { Double($0) * ($0 % 2 == 0 ? 5 : 6) }), "they do not agree")
    }

    func testItSurvivesBeingSaved() throws {
        let timing = SongTiming(fingerprint: "a", shift: -1.5, sureness: 0.98, part: .init(skipFrom: 3, resume: 5, later: 4), moves: [2: 0.6, 9: -0.5], words: [1: [3.25, 4]])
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
