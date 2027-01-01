// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// The numbers compared with come from the networks as their makers run them (`scripts/word-model`).
final class WordEarTests: XCTestCase {
    static let model: WordNet? = {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/words.model")
        return (try? Data(contentsOf: file)).flatMap { WordNet(model: $0) }
    }()

    func testTheNetworksSayWhatTheySayWhereTheyWereMade() throws {
        #if DEBUG
        throw XCTSkip("takes minutes without optimization; the workflow singing.yml runs it with")
        #else
        let net = try XCTUnwrap(Self.model)
        let sound = (0..<WordNet.chunk).map { i -> Float in
            let n = Double(i) / 22_050, turn = 2 * Double.pi
            let voice: Double = sin(turn * 0.7 * n) > 0 ? 0.2 * sin(turn * 220 * n + 3 * sin(turn * 5 * n)) : 0
            let tick: Double = sin(turn * 1.9 * n) > 0.3 ? 0.1 * sin(turn * 1300 * n) : 0
            return Float(voice + tick + 0.05 * sin(turn * 80 * n))
        }
        let began = Date()
        let out = net.hear(sound)
        print(String(format: "WORDS 23.8 s of sound took %.2f s", Date().timeIntervalSince(began)))
        XCTAssertEqual(out.count, WordNet.steps * WordNet.sounds)
        let wanted: [(step: Int, sound: Int, value: Float)] = [
            (60, 69, -9.373), (60, 17, -8.890), (60, 10, -16.295), (150, 17, -12.230), (150, 10, -16.927), (300, 69, -12.897),
            (451, 18, -9.124), (451, 10, -17.077), (600, 70, -14.106),
        ]
        for (step, sound, value) in wanted {
            XCTAssertEqual(out[step * WordNet.sounds + sound], value, accuracy: 0.5, "step \(step), sound \(sound)")
        }
        #endif
    }

    static let lexicon: WordSounds.Lexicon? = {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/words.sounds")
        return (try? String(contentsOf: file, encoding: .utf8)).map { WordSounds.Lexicon(text: $0) }
    }()

    func testWordsTheRulesGetWrongAreInTheList() throws {
        let lexicon = try XCTUnwrap(Self.lexicon)
        func names(_ word: String, _ tongue: WordSounds.Tongue) -> String { WordSounds.latin(word, tongue, lexicon).joined(separator: " ") }
        XCTAssertEqual(names("Thought", .english), "θ ɔː t")
        XCTAssertEqual(names("women", .english), "w ɪ m ɪ n")
        XCTAssertEqual(names("beaux", .french), "b o")
        XCTAssertFalse(names("zvyxq", .english).isEmpty, "a word nobody knows still goes by the rules")
        let line = WordPace.offsets(WordPace.filled([LyricLine(id: 0, time: 10, text: "paper boats"), LyricLine(id: 1, time: 14, text: "leaving")]))
        XCTAssertEqual(line[0].count, 2)
        XCTAssertEqual(line[0][0], 0)
        XCTAssertGreaterThan(line[0][1], 0.1)
        XCTAssertEqual(line[1], [0])
    }

    func testABrokenModelFileIsRefused() {
        XCTAssertNil(WordNet(model: Data()))
        XCTAssertNil(WordNet(model: Data("LBW2 and then nothing that makes sense".utf8)))
    }

    func testHowWordsSound() {
        func sounds(_ word: String, _ tongue: WordSounds.Tongue) -> [Int] { WordSounds.sounds(of: word, tongue) }
        XCTAssertEqual(sounds("paper ", .english), [22, 37, 22, 49])
        XCTAssertEqual(sounds("Boats,", .english), [3, 20, 26, 24])
        XCTAssertEqual(sounds("quietly", .english), [15, 33, 56, 50, 26, 16, 12])
        XCTAssertEqual(sounds("chanson", .french), [61, 44, 24, 47])
        XCTAssertEqual(sounds("lumière", .french), [16, 35, 17, 12, 50, 60])
        XCTAssertEqual(sounds("schöne", .german), [61, 48, 18, 6])
        XCTAssertEqual(sounds("mañana", .spanish), [17, 0, 57, 0, 18, 0])
        XCTAssertEqual("后来月亮小船学".map { sounds(String($0), .chinese) }, [[11, 20], [16, 1], [35, 50], [16, 14, 42, 40], [61, 14, 2], [28, 33, 0, 18], [61, 35, 50]])
        XCTAssertEqual(sounds("한", .korean), [11, 0, 18])
        XCTAssertEqual(sounds("글", .korean), [54, 62, 16])
        // A final consonant is said at the start of the next syllable when that starts with none: 음악 is "eumak".
        XCTAssertEqual(WordSounds.korean(Array("음악".unicodeScalars)), ["ʊ", "m", "a", "k"])
        // In a line each syllable is a piece of its own, and the consonant moves from one to the next.
        let line = WordSounds.sounds(of: ["음악 악"])[0]
        XCTAssertEqual(line.count, 3)
        XCTAssertEqual(line[0].count, 1)
        XCTAssertEqual(line[1].count, 3)
        XCTAssertEqual(line[2].count, 2, "a space ends it")
        XCTAssertEqual(WordSounds.korean(Array("값이".unicodeScalars)), ["ɡ", "a", "b", "s", "i"])
        XCTAssertEqual(WordSounds.korean(Array("작년".unicodeScalars)), ["dʒ", "a", "ŋ", "n", "j", "ʌ", "n"])
        XCTAssertEqual("ちいさな".flatMap { sounds(String($0), .japanese) }, [28, 12, 12, 24, 0, 18, 0])
        XCTAssertEqual(sounds("…", .english), [])
        XCTAssertFalse(sounds("Ночь", .other).isEmpty)
    }

    func testEveryPieceOfALineGetsItsOwnSounds() {
        let lines = ["小紙船 window 走", "Hello, — you"]
        for (line, row) in zip(lines, WordSounds.sounds(of: lines)) { XCTAssertEqual(row.count, LineProgress.tokens(line).count) }
        let kanji = Array(repeating: "小さな紙の船が川を下っていくのを見た", count: 6)
        for (line, row) in zip(kanji, WordSounds.sounds(of: kanji)) {
            XCTAssertEqual(row.count, LineProgress.tokens(line).count)
            XCTAssertFalse(row.contains { $0.isEmpty }, "every character is sung")
        }
    }

    func testSoundBroughtToAnotherRateKeepsItsPlace() {
        for rate in [44_100.0, 48_000, 96_000, 22_050] {
            var resampler = Resampler(from: rate, to: 22_050)
            let sound = (0..<Int(rate)).map { Float(sin(2 * Double.pi * 440 * Double($0) / rate)) }
            var out: [Float] = []
            for from in stride(from: 0, to: sound.count, by: 1000) { out += resampler.take(Array(sound[from..<min(from + 1000, sound.count)])) }
            XCTAssertEqual(Double(out.count), 22_050, accuracy: 40)
            for i in stride(from: 100, to: 20_000, by: 777) { XCTAssertEqual(Double(out[i]), sin(2 * Double.pi * 440 * Double(i) / 22_050), accuracy: 0.02, "\(rate) at \(i)") }
        }
    }

    /// The likeliest start is where the sound is, and all chances of a sound add up to one.
    func testChancesOfWhereASoundStarts() throws {
        let wide = 4, steps = 30
        var likely = [Float](repeating: -6, count: steps * wide)
        for t in 0..<steps { likely[t * wide] = -0.05 }
        for (t, s) in [(6, 2), (14, 3), (22, 2)] { likely[t * wide + s] = -0.02; likely[t * wide] = -5 }
        let symbols = [2, 3, 2].map { WordEar.Symbol(sound: $0, low: 0, high: steps - 1) }
        let chances = WordEar.chances(likely, wide: wide, from: 0, steps: steps, symbols, wanted: [true, true, false])
        XCTAssertNil(chances[2])
        for (n, at) in [(0, 6), (1, 14)] {
            let row = try XCTUnwrap(chances[n])
            XCTAssertEqual(row.indices.max { row[$0] < row[$1] }, at)
            XCTAssertGreaterThan(row[at], 0.8)
            // The very first step is left out: nothing can come before it.
            XCTAssertEqual(row.reduce(0, +), 1, accuracy: 0.05)
        }
    }

    /// Sounds 3, 5, 3 with "nothing new" between them, in a stretch of 20 steps.
    func testSymbolsAreFoundWhereTheySound() throws {
        var likely = [Float](repeating: -8, count: 20 * WordNet.sounds)
        for t in 0..<20 { likely[t * WordNet.sounds + WordSounds.nothing] = -0.1 }
        for (t, s) in [(4, 3), (5, 3), (9, 5), (15, 3)] {
            likely[t * WordNet.sounds + s] = -0.05
            likely[t * WordNet.sounds + WordSounds.nothing] = -6
        }
        func symbols(_ low: [Int], _ high: [Int]) -> [WordEar.Symbol] { zip([3, 5, 3], zip(low, high)).map { WordEar.Symbol(sound: $0, low: $1.0, high: $1.1) } }
        let found = try XCTUnwrap(WordEar.fit(likely, from: 0, steps: 20, symbols([0, 0, 0], [19, 19, 19])))
        XCTAssertEqual(found, [4...5, 9...9, 15...15])
        let kept = try XCTUnwrap(WordEar.fit(likely, from: 0, steps: 20, symbols([0, 6, 16], [7, 12, 19])))
        XCTAssertGreaterThanOrEqual(kept[2].lowerBound, 16, "no symbol sounds outside the time it may")
        XCTAssertNil(WordEar.fit(likely, from: 0, steps: 2, symbols([0, 0, 0], [1, 1, 1])), "three sounds do not fit into two steps")
        // Drawn to where nothing sounds, a symbol only goes there when the pull is stronger than what is heard.
        var pulled = symbols([0, 0, 0], [19, 19, 19])
        pulled[1].centre = 12
        pulled[1].pull = 0.5
        XCTAssertEqual(try XCTUnwrap(WordEar.fit(likely, from: 0, steps: 20, pulled))[1], 9...9)
        pulled[1].pull = 9
        XCTAssertEqual(try XCTUnwrap(WordEar.fit(likely, from: 0, steps: 20, pulled))[1].lowerBound, 12)
    }

    func testLyricsThatDoNotFitAreNotBelieved() {
        let times = (0..<20).map { Double($0) * 4 }
        func heard(_ score: (Int) -> Double, late: Double) -> [Int: WordEar.Line] {
            Dictionary(uniqueKeysWithValues: times.indices.map { ($0, WordEar.Line(starts: [times[$0] + late], score: score($0))) })
        }
        XCTAssertTrue(WordEar.believed(heard({ $0 == 3 ? -3 : -7 }, late: 0), times: times).isEmpty)
        XCTAssertEqual(WordEar.believed(heard({ _ in -2.5 }, late: 1.2), times: times).count, 20)
        var mixed = heard({ $0 % 3 == 0 ? -3 : -5 }, late: 0.5)
        mixed[5] = WordEar.Line(starts: [times[5] + 2.4], score: -5)
        XCTAssertNil(WordEar.believed(mixed, times: times)[5], "hardly heard, and not where the others are")
        XCTAssertNotNil(WordEar.believed(mixed, times: times)[7])
    }

    func testWordsHaveToFitBetterThanInAnotherOrder() {
        func heard(_ score: Double) -> [Int: WordEar.Line] { Dictionary(uniqueKeysWithValues: (0..<10).map { ($0, WordEar.Line(starts: [Double($0)], score: score)) }) }
        XCTAssertTrue(WordEar.isSung(heard(-6), better: 0.9, clear: -3), "a hard voice, but the right words")
        XCTAssertFalse(WordEar.isSung(heard(-4), better: 0.1, clear: -3), "a clear voice, and the words of another song")
        XCTAssertTrue(WordEar.isSung(heard(-2), better: 0, clear: -3), "the same line all through")
        XCTAssertFalse(WordEar.isSung([:], better: 1, clear: -3))
    }

    func testAVersionSungSlowerLiesOnASlope() throws {
        let times = (0..<20).map { Double($0) * 5 + 12 }
        var heard = Dictionary(uniqueKeysWithValues: times.indices.map { ($0, WordEar.Line(starts: [times[$0] * 1.06 + 3], score: -2.5)) })
        heard[4]?.starts = [90]
        let slope = try XCTUnwrap(WordEar.slope(of: heard, times: times))
        XCTAssertEqual(slope.stretch, 1.06, accuracy: 0.002)
        XCTAssertEqual(slope.sung(60), 66.6, accuracy: 0.1)
        // Two halves that are each right by themselves are a verse left out, and no other speed.
        for i in 10..<20 { heard[i]?.starts = [times[i] + 40] }
        XCTAssertNil(WordEar.slope(of: heard, times: times))
        let lines = times.enumerated().map { LyricLine(id: $0.offset, time: $0.element, text: "paper boats") }
        let timing = SongTiming.sloped(lines, slope)
        for (time, expected) in zip(times, SongTiming.expected(lines, timing: timing, shownLater: timing.shift)) {
            XCTAssertEqual(try XCTUnwrap(expected), time * 1.06 + 3, accuracy: 0.2)
        }
    }

    func testLyricsWithTheRightWordTimesAreConfirmed() {
        let own = (0..<20).map { i in (0..<4).map { Double(i) * 5 + Double($0) * 0.5 } }
        let heard = Dictionary(uniqueKeysWithValues: (0..<16).map { ($0, WordEar.Line(starts: own[$0].map { $0 + 0.1 }, score: -2)) })
        XCTAssertTrue(WordEar.confirms(heard, own: own))
        XCTAssertFalse(WordEar.confirms(heard.filter { $0.key < 10 }, own: own), "too little to go by")
        XCTAssertFalse(WordEar.confirms(heard.mapValues { WordEar.Line(starts: $0.starts.map { $0 + 0.4 }, score: -2) }, own: own))
        XCTAssertFalse(WordEar.confirms(heard, own: own.map { _ in [] }), "lines that came without word times")
        let lines = own.enumerated().map { LyricLine(id: $0.offset, time: $0.element[0], text: "paper boats are leaving") }
        var timing = SongTiming(fingerprint: SongTiming.fingerprint(of: lines), shift: 0, sureness: 0.9)
        XCTAssertTrue(timing.needsHearing(lines))
        timing.heardTimes = 3
        XCTAssertFalse(timing.needsHearing(lines))
    }

    func testWhatIsAlwaysHeardLateIsMovedBack() {
        XCTAssertEqual(WordSounds.lateness(of: ["Walking home", "一起回家"]), [0, 0.065])
        XCTAssertEqual(WordSounds.lateness(of: ["Walking home", "一緒", "かえろう", "집에 가자"]), [0, 0.045, 0.045, 0.045])
        let line = WordEar.Line(starts: [0.02, 1], score: -2)
        let moved = WordEar.punctual([1: line], [0, 0.045])[1]?.starts ?? []
        XCTAssertEqual(moved.count, 2)
        XCTAssertEqual(moved.first ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(moved.last ?? 0, 0.955, accuracy: 1e-9)
    }

    func testLinesThatComeInTime() {
        func found(_ offs: [Double]) -> [Int: WordEar.Line] {
            Dictionary(uniqueKeysWithValues: offs.enumerated().map { ($0.offset, WordEar.Line(starts: [Double($0.offset) * 5 + $0.element], score: -6)) })
        }
        let times = (0..<20).map { Double($0) * 5 }
        // All two seconds late is in time; here and there is not.
        XCTAssertTrue(WordEar.comesInTime(found((0..<20).map { $0 % 4 == 0 ? 0 : 2 + 0.1 * Double($0 % 5) }), times))
        XCTAssertFalse(WordEar.comesInTime(found((0..<20).map { Double($0 % 7) - 3 }), times))
        XCTAssertFalse(WordEar.comesInTime(found([0, 0, 0, 0, 0]), times), "too few to tell")
    }

    func testAFewChanceMatchesDoNotMoveTheSong() {
        XCTAssertEqual(WordEar.usualMove([-0.1, 0, 0, 0.3, 1.2, 2.9, 5.6, 7.4]), 0)
        XCTAssertEqual(WordEar.usualMove([1.2, 1.3, 1.1, 1.4, 5]), 1.3)
        XCTAssertEqual(WordEar.usualMove([1.2, 1.3, 1.1]), 0)
    }

    /// Real songs with every word timed by hand, fetched by the workflow `singing.yml`.
    func testWordsOfRealSongs() throws {
        guard let folder = ProcessInfo.processInfo.environment["LYRICBAR_SONGS"] else { throw XCTSkip("set LYRICBAR_SONGS to a folder of songs") }
        let net = try XCTUnwrap(Self.model)
        // The large network too, when there is one.
        let speech = ProcessInfo.processInfo.environment["LYRICBAR_SPEECH"].flatMap { SpeechNet(file: URL(fileURLWithPath: $0)) }
        print("WORDS with the large network: \(speech == nil ? "no" : "yes")")
        var heardErrors: [Double] = [], guessErrors: [Double] = [], mixedErrors: [Double] = [], lineErrors: [Double] = [], givenErrors: [Double] = [], freeErrors: [Double] = []
        var shifts: [Double: [Int]] = [:], sung: [Int] = [], early: [Int] = [], soon: [Double] = [], nearly: [Double] = [], known: [Double: [Int]] = [:], strange: [Int] = [], wrongly: [String] = [], picks: [Int] = [], passed: [(sounds: [[[Int]]], times: [Double])] = []
        var before: [[[Int]]]?, fooled = 0, number = 0, misplaced = 0, cutErrors: [Double] = [], paceErrors: [Double] = [], learnedErrors: [Double] = []
        var seed: UInt64 = 7
        func chance() -> Double { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Double(seed >> 40) / Double(1 << 24) }
        func share(_ errors: [Double], _ within: Double) -> Double { Double(errors.filter { abs($0) < within }.count) / Double(max(errors.count, 1)) }
        for file in try FileManager.default.contentsOfDirectory(atPath: folder).filter({ $0.hasSuffix(".f32") }).sorted() {
            let base = folder + "/" + String(file.dropLast(4))
            guard let table = try? String(contentsOfFile: base + ".words", encoding: .utf8) else { continue }
            var truth = table.split(whereSeparator: \.isNewline).dropFirst().compactMap { Double($0.split(separator: ",")[0]) }[...]
            var rows: [(time: Double, text: String, words: [Double])] = []
            for row in try String(contentsOfFile: base + ".csv", encoding: .utf8).split(whereSeparator: \.isNewline).dropFirst() {
                let parts = row.split(separator: ",", maxSplits: 2).map(String.init)
                guard parts.count == 3, let time = Double(parts[0]) else { continue }
                let text = parts[2].trimmingCharacters(in: CharacterSet(charactersIn: "\"")).split(separator: " ").joined(separator: " ")
                let count = text.split(separator: " ").count
                guard count > 0 else { continue }
                rows.append((time, text, Array(truth.prefix(count))))
                truth = truth.dropFirst(count)
            }
            guard truth.isEmpty, rows.last?.words.isEmpty == false else { print("WORDS \(file): the two tables do not match"); continue }
            // As lyrics on the web are: every line a little off, one in ten far off.
            var last = 0.0
            let lines = rows.enumerated().map { i, row -> LyricLine in
                var time = row.time + (chance() + chance() + chance() - 1.5) * 0.5
                if chance() < 0.1 { time += (chance() < 0.5 ? -1 : 1) * (1 + 2 * chance()) }
                last = max(last, time)
                return LyricLine(id: i, time: last, text: row.text)
            }
            let samples = try Data(contentsOf: URL(fileURLWithPath: base + ".f32")).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            let ear = WordEar(net: net, sampleRate: 48_000, speech: speech, lyrics: lines.map(\.text), patience: .infinity)
            let began = Date()
            ear.begin(at: 0)
            // Quieter than a recording, as with the player's volume turned down.
            for from in stride(from: 0, to: samples.count, by: 24_000) { ear.add(samples[from..<min(from + 24_000, samples.count)].map { $0 * 0.4 }) }
            ear.finish()
            let listened = Date().timeIntervalSince(began)
            if speech != nil, !ear.reads { print("WORDS \(file): this Mac was too slow for the large network") }
            let times = lines.map(\.time)
            let guess = WordPace.filled(lines)
            let sounds = WordSounds.sounds(of: lines.map(\.text), lexicon: Self.lexicon)
            let believed = ear.believed(sounds, times: times, pace: WordPace.offsets(guess))
            if let free = ear.placeFreely(sounds, duration: Double(samples.count) / 48_000) {
                var errors: [Double] = []
                for (i, row) in rows.enumerated() { if let starts = free.lines[i]?.starts, starts.count == row.words.count { errors += zip(starts, row.words).map { $0 - $1 } } }
                freeErrors += errors
                print(String(format: "WORDS %@ with no times at all: %.0f%% within 0.3 s", file, share(errors, 0.3) * 100))
            } else {
                print("WORDS \(file) with no times at all: no answer")
            }
            let placed = Date().timeIntervalSince(began) - listened
            // A video that starts 37 seconds before the song does, after so many seconds of singing.
            for much in [42.0, 60] {
                let begun = Date(), start = rows[0].words[0]
                let found = ear.shift(sounds, times: times.map { $0 - 37 }, range: -20...90, until: start + much)
                let offs = zip(rows, times).map { $0.words[0] - $1 }.sorted(), right = 37 + offs[offs.count / 2]
                let isClear = found?.isClear == true, isRight = abs((found?.by ?? -99) - right) < 0.8
                shifts[much, default: []].append(isClear ? (isRight ? 1 : -1) : 0)
                print(String(format: "WORDS %@ 37 s late, after %.0f s: %@ (found %+.1f s, lead %.0f, %.2f s to work out)", file, much, isClear ? (isRight ? "right" : "WRONG") : "not sure yet",
                             found?.by ?? 0, found?.lead ?? 0, Date().timeIntervalSince(begun)))
            }
            // A cover: sung 6% faster or slower than the lyrics say, and 8 seconds later.
            for speed in [0.94, 1.06] {
                let start = rows[0].words[0], given = times.map { ($0 - 8) / speed }
                let found = ear.shift(sounds, times: given, range: -30...60, until: start + 60, stretching: true)
                // Against where the lines really are: their given times are off on purpose, and a slow song has few in half a minute.
                let near: [Double] = rows.map { $0.words[0] }.filter { $0 > start + 30 && $0 < start + 60 }
                var offs: [Double] = []
                for real in near {
                    let asked: Double = (real - 8) / speed
                    offs.append(abs(real - (found?.sung(asked) ?? 0)))
                }
                offs.sort()
                let isClear = found?.isClear == true && !offs.isEmpty
                sung.append(isClear ? (offs[offs.count / 2] < 0.9 ? 1 : -1) : 0)
                print(String(format: "WORDS %@ sung at %.2f: %@ (found %.3f %+.1f s, lead %.0f)", file, speed, isClear ? "off by \(offs[offs.count / 2])" : "not sure", found?.stretch ?? 0, found?.by ?? 0, found?.lead ?? 0))
            }
            // As the app does it: a look every other second, then every four, until one of its rules is content. The lyrics are
            // given 3 s early, which is far off, and once shown a second early, as most are.
            for part in [0.0, 0.5] {
                let from = max(0, (rows.first { $0.words[0] >= rows[0].words[0] + part * (rows[rows.count - 1].words[0] - rows[0].words[0]) }?.words[0] ?? 0) - 1)
                let looking = WordEar(net: net, sampleRate: 48_000), early = times.map { $0 - 3 }
                looking.begin(at: from)
                func right(_ found: WordEar.Shift, _ after: Double) -> Double {
                    var offs: [Double] = []
                    for row in rows where row.words[0] > from && row.words[0] < from + 40 { offs.append(abs(found.sung(row.words[0] - 3) - row.words[0])) }
                    offs.sort()
                    return (offs.isEmpty ? 9 : offs[offs.count / 2]) < 1.2 ? after : -after
                }
                var last: WordEar.Shift?, lastSoon: WordEar.Shift?, at = Int(from * 48_000), answer = 0.0, near = 0.0
                for after in [8.0, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 33, 37, 41] where answer == 0 {
                    let to = min(samples.count, Int((from + after) * 48_000))
                    guard to > at else { break }
                    looking.add(Array(samples[at..<to]))
                    at = to
                    looking.peek()
                    if after < 45, let now = looking.shift(sounds, times: early, range: -20...60, fewest: 2, unfinished: true) {
                        if near == 0, now.isSoon(after: lastSoon, shown: 2) { near = right(now, after) }
                        if now.isSoon(after: lastSoon, shown: 0) { answer = right(now, after) }
                        lastSoon = now
                    }
                    guard answer == 0, after >= 12, let now = looking.shift(sounds, times: early, range: -20...60, stretching: true) else { continue }
                    let alone = after >= 24 && (after >= 35 ? now.isClear : now.isClearEarly)
                    if alone || now.isClear(with: last, isWide: true) { answer = right(now, after) }
                    last = now
                }
                nearly.append(near != 0 ? near : answer)
                soon.append(answer)
                if answer < 0 {
                    // The app looks once more.
                    let to = min(samples.count, Int((from + 50) * 48_000))
                    if to > at { looking.add(Array(samples[at..<to])); looking.peek() }
                    let again = looking.shift(sounds, times: times.map { $0 - 3 }, range: -20...60, stretching: true)
                    var offs: [Double] = []
                    for row in rows where row.words[0] > from && row.words[0] < from + 40 {
                        let said: Double = again?.sung(row.words[0] - 3) ?? 99
                        offs.append(abs(said - row.words[0]))
                    }
                    offs.sort()
                    let isRight = again?.isClear == true && !offs.isEmpty && offs[offs.count / 2] < 1.2
                    wrongly.append(file + (isRight ? ": put right at 50 s" : ": not put right at 50 s"))
                }
                if answer < 0 { wrongly.append(String(format: "%@ from %.0f at %.0f s: lead %.0f, %.2f a sound, agreement %.2f, alone clear: %@", file, from, -answer, last?.lead ?? 0, last?.leadPerSound ?? 0, last?.agreement ?? 0, last?.isClear == true ? "yes" : "no")) }
                // A part of a long video: neither the song nor the place in it is known. Compared with every song before, with and without the right one.
                guard passed.count >= 3 else { continue }
                let ear = WordEar(net: net, sampleRate: 48_000)
                ear.begin(at: 1_000)
                var heardTo = Int(from * 48_000)
                let pool = passed.enumerated().map { (name: "song \($0.offset)", sounds: $0.element.sounds, times: $0.element.times) }
                for after in [27.0, 47, 67, 87] {
                    let to = min(samples.count, Int((from + after) * 48_000))
                    guard to > heardTo else { break }
                    ear.add(Array(samples[heardTo..<to]))
                    heardTo = to
                    ear.peek()
                    let found = ear.recognize(pool + [("this", sounds, times)])
                    let isRight = found?.index == pool.count && abs((found?.shift.by ?? 0) - (1_000 - from)) < 2
                    known[after, default: []].append(found == nil ? 0 : isRight ? 1 : -1)
                    strange.append(ear.recognize(pool) == nil ? 0 : 1)
                }
            }
            // Sooner than a whole stretch: what is looked at early changes nothing later.
            do {
                let start = rows[0].words[0], quick = WordEar(net: net, sampleRate: 48_000), usual = WordEar(net: net, sampleRate: 48_000)
                let upTo = min(samples.count, Int((start + 30) * 48_000)), on = min(samples.count, upTo + 30 * 48_000)
                quick.begin(at: 0)
                usual.begin(at: 0)
                quick.add(Array(samples[..<upTo]))
                quick.peek()
                let found = quick.shift(sounds, times: times.map { $0 - 9 }, range: -30...60, stretching: true)
                let offs = zip(rows, times).map { $0.words[0] - $1 }.sorted(), right = 9 + offs[offs.count / 2]
                early.append(found?.isClear == true ? (abs((found?.sung(times[2] - 9) ?? -99) - times[2] + 9 - right) < 1.2 ? 1 : -1) : 0)
                if number % 4 == 0 {
                    quick.add(Array(samples[upTo..<on]))
                    usual.add(Array(samples[..<on]))
                    let one = quick.shift(sounds, times: times, range: -12...12), other = usual.shift(sounds, times: times, range: -12...12)
                    if let one, let other, one.isClear, other.isClear { XCTAssertEqual(one.by, other.by, accuracy: 0.1) }
                }
            }
            // The right lyrics among those of other songs, and only those of other songs.
            if passed.count >= 3 {
                let begun = Date()
                let wrong = passed.suffix(5).map { (sounds: $0.sounds, times: $0.times) }
                let first = WordEar(net: net, sampleRate: 48_000)
                first.begin(at: 0)
                first.add(Array(samples.prefix(Int((rows[0].words[0] + 55) * 48_000))))
                let with = first.pick(wrong + [(sounds, times.map { $0 - 6 })], range: -30...60), without = first.pick(wrong, range: -30...60)
                picks.append(with == nil ? 0 : with?.index == wrong.count ? 1 : -1)
                picks.append(without == nil ? 2 : -1)
                for found in [with, without] {
                    guard let found, found.index < wrong.count else { continue }
                    wrongly.append(String(format: "%@ given another song's lyrics (%d back): lead %.0f, %.2f a sound, agreement %.2f, stretch %.3f", file, wrong.count - found.index, found.shift.lead, found.shift.leadPerSound, found.shift.agreement, found.shift.stretch))
                }
                // What was heard goes on with other lyrics.
                let later = WordEar(net: net, sampleRate: 48_000, before: first.heard)
                XCTAssertEqual(later.heardSeconds, first.heardSeconds)
                XCTAssertEqual(later.shift(sounds, times: times, range: -12...12)?.by ?? 0, first.shift(sounds, times: times, range: -12...12)?.by ?? 0, accuracy: 1e-6)
                print(String(format: "WORDS %@ right lyrics among others: %@; only others: %@ (%.1f s)", file, with == nil ? "none picked" : with?.index == wrong.count ? "picked" : "WRONG", without == nil ? "none picked" : "WRONG", Date().timeIntervalSince(begun)))
            }
            passed.append((sounds, times))
            // A scene of 15 seconds in the middle that the lyrics know nothing of.
            if rows.count >= 16 {
                let m = rows.count / 2
                let found = ear.shift(sounds, times: times.enumerated().map { $0.offset < m ? $0.element : $0.element - 15 }, range: -40...60,
                                      since: rows[m].words[0] - 1, line: m, until: rows[m].words[0] + 50)
                let offs = Array(zip(rows, times)).dropFirst(m).map { $0.words[0] - $1 }.sorted(), right = 15 + offs[offs.count / 2]
                let isClear = found?.isCertain == true
                shifts[-1, default: []].append(isClear ? (abs((found?.by ?? -99) - right) < 0.8 ? 1 : -1) : 0)
            }
            // The words of the song before, at this one's times.
            if let other = before {
                let mixed = sounds.indices.map { other[$0 % other.count] }
                let place = ear.shift(mixed, times: times, range: -20...90, until: rows[0].words[0] + 60)
                print(String(format: "WORDS %@ with another song's lyrics: lead %.0f, %.2f a sound, %.0f%% agree", file, place?.lead ?? 0, place?.leadPerSound ?? 0, (place?.agreement ?? 0) * 100))
                misplaced += place?.isClear == true ? 1 : 0
                let wrong = ear.believed(mixed, times: times, lines: []).count, anywhere = ear.placeFreely(mixed, duration: Double(samples.count) / 48_000)?.lines.count ?? 0
                print("WORDS \(file) with another song's lyrics: \(wrong) lines believed, \(anywhere) with no times")
                // A song that says much the same all through is fooled with and without times.
                fooled += wrong > 0 || anywhere > 0 ? 1 : 0
            }
            before = sounds
            // The first play: each line in the rhythm of the ones that were heard twenty seconds before it or earlier.
            let given = rows.enumerated().map { LyricLine(id: $0.offset, time: $0.element.words[0], text: $0.element.text) }, first = WordPace.filled(given)
            for (i, row) in rows.enumerated() where row.words.count >= 2 && first[i].pace.count == row.words.count {
                let known = believed.filter { j, line in j < i && (line.starts.last ?? .infinity) < row.words[0] - 22 }.mapValues(\.starts)
                let pace = WordPace.learned(given, heard: known)[i] ?? first[i].pace.map { $0.time - row.words[0] }
                for j in 1..<row.words.count {
                    paceErrors.append(first[i].pace[j].time - row.words[j])
                    learnedErrors.append(row.words[0] + pace[j] - row.words[j])
                }
            }
            // As on television: a third of the song is cut away, and nobody says which.
            if number % 4 == 0, rows.count >= 12 {
                let a = rows.count / 3, b = a + rows.count / 3
                let from = rows[a].words[0] - 0.2, to = rows[b].words[0] - 0.2
                let short = Array(samples[..<Int(from * 48_000)] + samples[Int(to * 48_000)...])
                let ear = WordEar(net: net, sampleRate: 48_000)
                ear.begin(at: 0)
                ear.add(short)
                ear.finish()
                if let whole = ear.placeFreely(sounds, duration: Double(short.count) / 48_000) {
                    var errors: [Double] = []
                    for (i, row) in rows.enumerated() where !(a..<b).contains(i) {
                        guard let starts = whole.lines[i]?.starts, starts.count == row.words.count else { continue }
                        errors += zip(starts, row.words).map { $0 - ($1 - (i >= b ? to - from : 0)) }
                    }
                    cutErrors += errors
                    print(String(format: "WORDS %@ with a third cut away: %.0f%% within 0.3 s, %ld of %ld cut lines left out, %ld others", file, share(errors, 0.3) * 100,
                                 whole.absent.intersection(a..<b).count, b - a, whole.absent.subtracting(a..<b).count))
                } else {
                    print("WORDS \(file) with a third cut away: no answer")
                }
            }
            number += 1
            var here: [Double] = [], hereGuess: [Double] = []
            for (i, row) in rows.enumerated() {
                let guessed = guess[i].pace.count == row.words.count ? guess[i].pace.map(\.time) : [Double](repeating: times[i], count: row.words.count)
                let heard = believed[i].flatMap { $0.starts.count == row.words.count ? $0.starts : nil }
                for (j, real) in row.words.enumerated() {
                    guessErrors.append(guessed[j] - real)
                    hereGuess.append(guessed[j] - real)
                    mixedErrors.append((heard?[j] ?? guessed[j]) - real)
                    here.append((heard?[j] ?? guessed[j]) - real)
                    if let heard { heardErrors.append(heard[j] - real) }
                }
                lineErrors.append((heard?[0] ?? times[i]) - row.words[0])
                givenErrors.append(times[i] - row.words[0])
            }
            print(String(format: "WORDS %@: %.0f%% of words within 0.3 s (the guess: %.0f%%), %ld of %ld lines heard, %.0f s of song took %.1f s to hear and %.2f s to place", file,
                         share(here, 0.3) * 100, share(hereGuess, 0.3) * 100, believed.count, lines.count, Double(samples.count) / 48_000, listened, placed))
        }
        guard !mixedErrors.isEmpty else { return XCTFail("no songs") }
        for (name, errors) in [("all words", mixedErrors), ("words of believed lines", heardErrors), ("the guess", guessErrors), ("line starts", lineErrors), ("line starts as given", givenErrors), ("text without times", freeErrors), ("a third cut away", cutErrors), ("pace from the right line start", paceErrors), ("rhythm learned while it plays", learnedErrors)] {
            print(String(format: "WORDS %@ (%ld): within 0.1 s %.1f%%, 0.2 s %.1f%%, 0.3 s %.1f%%, 0.5 s %.1f%%; more than a second off %.1f%%", name, errors.count,
                         share(errors, 0.1) * 100, share(errors, 0.2) * 100, share(errors, 0.3) * 100, share(errors, 0.5) * 100, (1 - share(errors, 1)) * 100))
        }
        for (much, all) in shifts.sorted(by: { $0.key < $1.key }) {
            print("WORDS \(much < 0 ? "a scene of 15 s in the middle, after 50 s" : "37 s late, after \(Int(much)) s") of singing: \(all.filter { $0 == 1 }.count) of \(all.count) found, \(all.filter { $0 == -1 }.count) wrongly")
            XCTAssertFalse(all.contains(-1))
        }
        print("WORDS sung 6% faster or slower: \(sung.filter { $0 == 1 }.count) of \(sung.count) found, \(sung.filter { $0 == -1 }.count) wrongly")
        print("WORDS lyrics picked by hearing: \(picks.filter { $0 == 1 }.count) of \(picks.count / 2) right, \(picks.filter { $0 == -1 }.count) wrong")
        for limit in [10.0, 12, 14, 18, 22, 28, 41] { print("WORDS a second off, put right within \(Int(limit)) s of singing: \(nearly.filter { $0 > 0 && $0 <= limit }.count) of \(nearly.count), \(nearly.filter { $0 < 0 && $0 >= -limit }.count) wrongly") }
        XCTAssertLessThanOrEqual(nearly.filter { $0 < 0 }.count, 2)
        for limit in [12.0, 16, 20, 24, 28, 41] { print("WORDS placed within \(Int(limit)) s of singing: \(soon.filter { $0 > 0 && $0 <= limit }.count) of \(soon.count), \(soon.filter { $0 < 0 && $0 >= -limit }.count) wrongly") }
        for one in wrongly { print("WORDS placed wrongly: \(one)") }
        XCTAssertLessThanOrEqual(soon.filter { $0 < 0 }.count, 1)
        for (after, results) in known.sorted(by: { $0.key < $1.key }) {
            print("WORDS which song it is, after \(Int(after)) s from anywhere: \(results.filter { $0 == 1 }.count) of \(results.count) known, \(results.filter { $0 == -1 }.count) wrongly")
        }
        print("WORDS which song it is, when it is none of them: taken for one \(strange.reduce(0, +)) times in \(strange.count)")
        XCTAssertLessThanOrEqual(strange.reduce(0, +), strange.count / 50)
        print("WORDS after only 30 s of singing: \(early.filter { $0 == 1 }.count) of \(early.count) found, \(early.filter { $0 == -1 }.count) wrongly")
        XCTAssertFalse(picks.contains(-1))
        XCTAssertFalse(early.contains(-1))
        XCTAssertLessThanOrEqual(sung.filter { $0 == -1 }.count, 1)
        XCTAssertGreaterThanOrEqual(sung.filter { $0 == 1 }.count, sung.count / 2)
        XCTAssertLessThanOrEqual(misplaced, 1, "another song's lyrics were given a place")
        let late: [Int] = shifts[60] ?? []
        XCTAssertGreaterThanOrEqual(Double(late.filter { $0 == 1 }.count), Double(late.count) * 0.7)
        XCTAssertLessThanOrEqual(fooled, 1, "another song's lyrics were taken for this one's")
        XCTAssertGreaterThan(share(mixedErrors, 0.3), 0.89)
        XCTAssertGreaterThan(share(mixedErrors, 0.3), share(guessErrors, 0.3) + 0.1)
    }

    /// Writes the voice out of every song in a folder next to it, for the workflow "Hearing".
    func testWritesTheVoiceAlone() throws {
        guard let folder = ProcessInfo.processInfo.environment["LYRICBAR_VOICES"] else { throw XCTSkip("no songs") }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let net = try XCTUnwrap(WordNet(model: try Data(contentsOf: root.appendingPathComponent("Resources/words.model"))))
        let margin = WordNet.margin * WordNet.stride, used = WordNet.chunk - 2 * margin
        for file in try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil) where file.pathExtension == "f32" {
            let sound = try Data(contentsOf: file).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            let power = sound.reduce(0) { $0 + Double($1) * Double($1) } / Double(max(1, sound.count)), gain = Float(0.28 / max(1e-4, power.squareRoot()))
            var out: [Float] = [], at = -margin
            while at + margin < sound.count {
                let part = (at..<(at + WordNet.chunk)).map { $0 >= 0 && $0 < sound.count ? sound[$0] * gain : 0 }
                out += net.hearing(part).voice[margin..<(margin + used)]
                at += used
            }
            try out.withUnsafeBytes { Data($0) }.write(to: file.deletingPathExtension().appendingPathExtension("voice"))
        }
    }
}
