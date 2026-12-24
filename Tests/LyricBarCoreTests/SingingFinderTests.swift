// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// The numbers compared with come from the scripts the network was made with (`scripts/singing-model/export.py`).
final class SingingFinderTests: XCTestCase {
    private let texts = [
        "paper boats are leaving now", "seven lanterns on the hill", "nobody told the river", "carry all my letters home",
        "winter kitchens smell of rain", "open every window wide", "copper bells are ringing low", "follow me across the bridge",
    ]
    private let starts: [Double] = [10, 14, 18, 25, 29, 33, 50, 54]
    private var lines: [(time: Double, text: String)] { zip(starts, texts).map { (time: $0, text: $1) } }

    func testTheNetworkSaysWhatItSaidWhenItWasMade() {
        let frames = 300
        var power = [Float](repeating: 0, count: frames * 48)
        for t in 0..<frames {
            for m in 0..<48 {
                let wave = 1.2 + sin(0.13 * Double(t) * Double(1 + m % 5) + Double(m))
                let burst = (t / 75) % 2 == 1 && m % 7 == 3 ? 21.0 : 1.0
                power[t * 48 + m] = Float(1e-5 * wave * burst * exp(-Double(m) / 20))
            }
        }
        let out = SingingFinder.chances(power: power, heard: [Bool](repeating: true, count: frames))
        XCTAssertEqual(out.count, 150)
        for (step, wanted) in [0: 0.2163, 5: 0.2581, 20: 0.1304, 45: 0.3446, 60: 0.101, 90: 0.2333, 120: 0.3658, 149: 0.2805] {
            XCTAssertEqual(out[step], wanted, accuracy: 0.002, "step \(step)")
        }
    }

    func testTheTemplateIsTheSame() {
        XCTAssertEqual(texts.map(SingingFinder.units), [7, 7, 7, 7, 7, 8, 7, 7])
        XCTAssertEqual(SingingFinder.units("小紙船 window"), 5)
        let template = SingingFinder.template(lines)
        XCTAssertEqual(template.count, 1725)
        XCTAssertEqual(template.reduce(0, +), 830.58, accuracy: 0.01)
    }

    private func sung(late by: Double) -> [Double] {
        let moved = SingingFinder.template(lines.map { (time: $0.time + by, text: $0.text) })
        return Array((moved + [Double](repeating: 0, count: 1700)).prefix(1700))
    }

    func testTheSignsAreTheSame() throws {
        var chances = [Double](repeating: 0, count: 1700)
        let source = sung(late: 2.4)
        let end = SingingFinder.template(lines.map { (time: $0.time + 2.4, text: $0.text) }).count
        for i in 0..<min(1700, end) { chances[i] = source[i] }
        let heard = (0..<1700).map { $0 >= 100 && $0 < 1650 }
        for i in heard.indices where !heard[i] { chances[i] = 0 }
        let found = try XCTUnwrap(SingingFinder.fits(chances: chances, heard: heard, template: SingingFinder.template(lines), range: -12...12))
        XCTAssertEqual(found.shift, 2.4, accuracy: 0.001)
        for (sign, wanted) in zip(found.signs, [0.99869, 0.61130, 0.70187, 4.12713, 0.62140, 1.01520, 1]) { XCTAssertEqual(sign, wanted, accuracy: 0.002) }
    }

    func testLyricsThatFitAreLeftAndOnesThatDoNotAreFound() throws {
        for late in [0.0, -3.2, 7.5] {
            let answer = try XCTUnwrap(SingingFinder.match(
                chances: sung(late: late), heard: [Bool](repeating: true, count: 1700), template: SingingFinder.template(lines), range: -9...12))
            XCTAssertEqual(answer.shift, late, accuracy: 0.05)
            XCTAssertTrue(SingingFinder.isSure(answer, range: -9...12))
        }
    }

    func testItIsNotSureOfSingingThatHasNothingToDoWithTheLyrics() throws {
        // Somebody sings four seconds on, four seconds off, all the way through.
        let chances = (0..<1700).map { ($0 / 100) % 2 == 0 ? 0.9 : 0.1 }
        let answer = try XCTUnwrap(SingingFinder.match(chances: chances, heard: [Bool](repeating: true, count: 1700), template: SingingFinder.template(lines), range: -12...12))
        XCTAssertFalse(SingingFinder.isSure(answer, range: -12...12), "\(answer)")
        // And never of a short piece of a song.
        XCTAssertFalse(SingingFinder.isSure(.init(shift: 1, sureness: 0.99, heard: 40), range: -12...12))
        XCTAssertFalse(SingingFinder.isSure(.init(shift: 1, sureness: 0.99, heard: 70), range: -20...90))
    }

    func testSoundIsCountedByItsPlaceInTheSong() {
        for rate in [48_000.0, 44_100] {
            var finder = SingingFinder(sampleRate: rate)
            let second = (0..<Int(rate)).map { Float(0.3 * sin(2 * Double.pi * 440 * Double($0) / rate)) }
            finder.begin(at: 10)
            for _ in 0..<3 { finder.add(second) }
            XCTAssertEqual(finder.heardSeconds, 3, accuracy: 0.1)
            // The same part again adds nothing, another part does.
            finder.begin(at: 11)
            finder.add(second)
            XCTAssertEqual(finder.heardSeconds, 3, accuracy: 0.1)
            finder.begin(at: 30)
            finder.add(second)
            XCTAssertEqual(finder.heardSeconds, 4, accuracy: 0.15)
            let heard = finder.singing().heard
            XCTAssertFalse(heard[200])
            XCTAssertTrue(heard[260])
            XCTAssertFalse(heard[600])
            XCTAssertTrue(heard[760])
        }
    }

    /// Real songs, when a folder with them is given: each as `name.f32` (one channel, 48,000 samples a second) and
    /// `name.csv` (start_time,end_time,lyrics_line). The songs are not in the repository; `.github/workflows/singing.yml`
    /// fetches a few.
    func testRealSongs() throws {
        guard let folder = ProcessInfo.processInfo.environment["LYRICBAR_SONGS"] else { throw XCTSkip("set LYRICBAR_SONGS to a folder of songs") }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".f32") }.sorted()
        var sure = 0, right = 0, tried = 0
        var cutSongs = 0, found = 0, linesBefore = 0.0, linesAfter = 0.0, split = 0, whole = 0, strays = 0, harmed = 0
        for file in files {
            let base = folder + "/" + String(file.dropLast(4))
            let lines = try String(contentsOfFile: base + ".csv", encoding: .utf8).split(whereSeparator: \.isNewline).dropFirst().compactMap { row -> (time: Double, text: String)? in
                let parts = row.split(separator: ",", maxSplits: 2).map(String.init)
                guard parts.count == 3, let time = Double(parts[0]) else { return nil }
                return (time, parts[2])
            }
            let samples = try Data(contentsOf: URL(fileURLWithPath: base + ".f32")).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            for off in [0.0, 4.3, -6.1] {
                let moved = lines.map { (time: $0.time - off, text: $0.text) }.filter { $0.time > 0 }
                var finder = SingingFinder(sampleRate: 48_000)
                finder.begin(at: 0)
                let began = Date()
                for from in stride(from: 0, to: min(samples.count, 48_000 * 180), by: 24_000) { finder.add(Array(samples[from..<min(from + 24_000, samples.count)])) }
                let heardIn = Date().timeIntervalSince(began)
                guard let answer = finder.answer(lines: moved, range: -12...12) else { continue }
                let isSure = SingingFinder.isSure(answer, range: -12...12)
                tried += 1
                if isSure { sure += 1 }
                if isSure, abs(answer.shift - off) < 0.8 { right += 1 }
                print(String(format: "SINGING %@ off %+.1f: said %+.2f, %.0f%% sure%@ (%.1f s to hear, %.1f s to answer)", file, off, answer.shift, answer.sureness * 100,
                             isSure ? (abs(answer.shift - off) < 0.8 ? " RIGHT" : " WRONG") : "", heardIn, Date().timeIntervalSince(began) - heardIn))
            }
            // The same recording with six seconds taken out of its middle, as a radio edit has, and the full song's lyrics.
            func lyric(_ rows: [(time: Double, text: String)]) -> [LyricLine] { rows.enumerated().map { LyricLine(id: $0.offset, time: $0.element.time, text: $0.element.text) } }
            func judge(_ sound: [Float]) -> (timing: SongTiming?, shift: Double, seconds: Double) {
                var finder = SingingFinder(sampleRate: 48_000)
                finder.begin(at: 0)
                for from in stride(from: 0, to: min(sound.count, 48_000 * 420), by: 24_000) { finder.add(Array(sound[from..<min(from + 24_000, sound.count)])) }
                let began = Date()
                let answer = finder.answer(lines: lines, range: -12...12)
                return (finder.timing(for: lyric(lines), answer: answer, range: -12...12), answer?.shift ?? 0, Date().timeIntervalSince(began))
            }
            let length = Double(samples.count) / 48_000
            guard length > 100 else { continue }
            let at = (length * 0.5).rounded(), gone = 6.0
            let edited = Array(samples[0..<Int(at * 48_000)]) + Array(samples[Int((at + gone) * 48_000)...])
            func share(_ shown: [LyricLine], shift: Double) -> Double {
                var good = 0, all = 0
                for line in lines where line.time < at || line.time >= at + gone {
                    all += 1
                    let real = line.time < at ? line.time : line.time - gone
                    if shown.contains(where: { $0.text == line.text && abs($0.time + shift - real) < 0.8 }) { good += 1 }
                }
                return Double(good) / Double(max(all, 1))
            }
            let one = judge(edited)
            cutSongs += 1
            if let timing = one.timing, timing.part != nil {
                found += 1
                linesBefore += share(lyric(lines), shift: one.shift)
                linesAfter += share(timing.repaired(lyric(lines)), shift: timing.shift)
            }
            // And as it is: nothing should be taken apart.
            let as_is = judge(samples)
            whole += 1
            if as_is.timing?.part != nil { split += 1 }
            if let timing = as_is.timing {
                for (line, by) in timing.moves {
                    strays += 1
                    if abs(by + timing.shift) > 0.5 { harmed += 1 }
                }
            }
            print(String(format: "SINGING CUT %@: %@ (%.1f s to work out); whole: %@, %ld single lines moved", file,
                         one.timing?.part.map { String(format: "break at line %ld, %+.2f s", $0.resume + 1, $0.later) } ?? "no break found", one.seconds,
                         as_is.timing?.part == nil ? "left whole" : "SPLIT", as_is.timing?.moves.count ?? 0))
        }
        print(String(format: "SINGING TOTAL CUT: %ld songs cut, break found in %ld, lines right in those %.0f%% before, %.0f%% after; %ld of %ld whole songs split; %ld right lines moved, %ld by more than half a second",
                     cutSongs, found, 100 * linesBefore / Double(max(found, 1)), 100 * linesAfter / Double(max(found, 1)), split, whole, strays, harmed))
        XCTAssertLessThanOrEqual(split, 1)
        if found > 0 { XCTAssertGreaterThan(linesAfter, linesBefore) }
        print("SINGING TOTAL: \(tried) tries, sure \(sure), right \(right)")
        XCTAssertGreaterThan(sure, tried / 3)
        XCTAssertGreaterThanOrEqual(Double(right), Double(sure) * 0.95)
    }
}
