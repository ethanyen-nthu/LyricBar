// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class WordWeaveTests: XCTestCase {
    // Made-up lines, sung a word every half second.
    private let said = [
        "paper boats are leaving now", "seven lanterns on the hill", "nobody told the river",
        "carry all my letters home", "winter kitchens smell of rain", "open every window wide",
        "copper bells are ringing low", "follow me across the bridge",
    ]

    private func record(_ lrc: String) -> LRCLIBRecord {
        LRCLIBRecord(id: 1, trackName: "Song", artistName: "Band", albumName: nil, duration: 200, instrumental: false, plainLyrics: nil, syncedLyrics: lrc)
    }

    private func stamp(_ t: Double) -> String { String(format: "%02d:%05.2f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) }

    /// The same words at each of these moments, `gap` seconds apart.
    private func timed(_ starts: [Double], _ words: [String], gap: Double) -> String {
        var rows: [String] = []
        for start in starts {
            var row = "[" + stamp(start) + "]"
            for (i, word) in words.enumerated() { row += "<" + stamp(start + Double(i) * gap) + ">" + word }
            rows.append(row)
        }
        return rows.joined(separator: "\n")
    }

    /// Each line ten seconds after the last, words half a second apart.
    private func lineTimed(from start: Double = 10) -> String {
        said.enumerated().map { "[\(stamp(start + Double($0.offset) * 10))]\($0.element)" }.joined(separator: "\n")
    }

    private func wordTimed(from start: Double = 10, perLine: Int) -> String {
        var words: [(time: Double, text: String)] = []
        for (i, line) in said.enumerated() {
            for (j, word) in line.split(separator: " ").enumerated() {
                words.append((time: start + Double(i) * 10 + Double(j) * 0.5, text: String(word)))
            }
        }
        var rows: [String] = []
        for from in stride(from: 0, to: words.count, by: perLine) {
            let row = words[from..<min(from + perLine, words.count)]
            rows.append("[" + stamp(words[from].time) + "]" + row.map { "<" + stamp($0.time) + ">" + $0.text + " " }.joined())
        }
        return rows.joined(separator: "\n")
    }

    func testCopiesSplitIntoOtherLinesStillGiveEveryWordItsTime() throws {
        // Seven words to a line: no line of the one is a line of the other.
        let woven = try XCTUnwrap(WordWeave.woven(record(lineTimed()), with: record(wordTimed(perLine: 7))))
        let lines = LRC.parse(woven.syncedLyrics ?? "")
        XCTAssertEqual(lines.map(\.text), said)
        for (i, line) in lines.enumerated() {
            XCTAssertEqual(line.time, 10 + Double(i) * 10, accuracy: 0.05)
            for (j, word) in line.words.enumerated() { XCTAssertEqual(word.time, line.time + Double(j) * 0.5, accuracy: 0.05, "line \(i) word \(j)") }
        }
    }

    func testACopyWithALongerIntroIsMovedOntoTheseLines() throws {
        let woven = try XCTUnwrap(WordWeave.woven(record(lineTimed(from: 24)), with: record(wordTimed(from: 10, perLine: 7))))
        let line = try XCTUnwrap(LRC.parse(woven.syncedLyrics ?? "").first)
        XCTAssertEqual(line.words[2].time, 25, accuracy: 0.05)
    }

    func testAnotherSongIsNotWoven() {
        let other = timed((0..<8).map { 10 + Double($0) * 10 }, ["quick ", "foxes ", "jump"], gap: 0.5)
        XCTAssertNil(WordWeave.woven(record(lineTimed()), with: record(other)))
        XCTAssertNil(WordWeave.woven(record(lineTimed()), with: record(lineTimed())), "nothing to take from a copy without word times")
    }

    func testARomanizedCopyIsKnownByWhenItsLinesBegin() {
        // Lines at uneven moments, so that they cannot meet by chance.
        let starts: [Double] = (0..<16).map { n in
            let uneven = Double(n * n % 7) * 0.61
            return 8 + Double(n) * 5 + uneven
        }
        let latin = starts.map { "[" + stamp($0) + "]kaze no uta ga kikoeru" }.joined(separator: "\n")
        let kana = timed(starts.map { $0 + 0.1 }, ["かぜの", "うたが", "きこえる"], gap: 0.8)
        XCTAssertEqual(WordWeave.respelled(record(latin), with: record(kana))?.syncedLyrics, kana)
        let later = timed(starts.map { $0 * 1.21 }, ["かぜの", "うたが"], gap: 0.9)
        XCTAssertNil(WordWeave.respelled(record(latin), with: record(later)))
    }

    func testAWordNobodyTimedGoesBetweenItsNeighbours() throws {
        let filled = try XCTUnwrap(WordWeave.fill([nil, 4, nil, 6, nil], tokens: ["a", "b", "c", "d", "e"]))
        XCTAssertEqual(filled[2], 5, accuracy: 0.001)
        XCTAssertLessThan(filled[0], 4)
        XCTAssertGreaterThan(filled[4], 6)
        XCTAssertNil(WordWeave.fill([nil, nil], tokens: ["a", "b"]))
    }
}

final class WordPaceTests: XCTestCase {
    func testLinesWithoutWordTimesGetAPaceAndOthersAreLeftAlone() throws {
        let lines = LRC.parse("[00:10.00]one extraordinarily long word\n[00:14.00]<00:14.00>timed <00:15.00>already\n[00:18.00]and a short one\n[00:40.00]")
        let filled = WordPace.filled(lines)
        XCTAssertEqual(filled[0].pace.count, 4)
        XCTAssertTrue(filled[1].pace.isEmpty)
        XCTAssertEqual(filled[0].pace[0].time, 10, accuracy: 0.001)
        // A long word is given longer than a short one.
        XCTAssertGreaterThan(filled[0].pace[2].time - filled[0].pace[1].time, 2 * (filled[0].pace[1].time - filled[0].pace[0].time))
        XCTAssertLessThan(try XCTUnwrap(filled[0].pace.last).time, 14)
        // The rest before the next line is not sung through.
        XCTAssertLessThan(try XCTUnwrap(filled[2].pace.last).time, 24)
    }

    func testALineWithAPaceIsLitByIt() {
        let lines = WordPace.filled(LRC.parse("[00:10.00]one extraordinarily long word\n[00:14.00]next line here"))
        let second = lines[0].pace[1].time
        let tokens = LineProgress.tokens(lines[0].text)
        func lit(_ time: Double) -> Int { LineProgress.litCount(tokens: tokens, fraction: LineProgress.fraction(index: 0, in: lines, at: time)) }
        XCTAssertEqual(lit(9.9), 0)
        XCTAssertEqual(lit(second - 0.03), 1)
        XCTAssertEqual(lit(second + 0.03), 2)
    }

    /// What every frame of the word lighting costs. The numbers are for reading; the check is that nothing changed.
    func testTheLineIsWeighedOnceAndSaysTheSame() throws {
        let lines = WordPace.filled(LRC.parse("[00:10.00]nobody told the river where the paper boats were going\n[00:16.00]next line here"))
        let clock = try XCTUnwrap(LineClock(index: 0, in: lines))
        let meter = LineMeter.of(lines[0].text)
        XCTAssertEqual(meter.tokens, LineProgress.tokens(lines[0].text))
        XCTAssertTrue(meter === LineMeter.of(lines[0].text))
        for step in 0..<140 {
            let time = 9.5 + Double(step) * 0.05
            let share = LineProgress.fraction(index: 0, in: lines, at: time)
            XCTAssertEqual(clock.fraction(at: time), share, accuracy: 1e-9)
            // The words lit are the ones whose time has come.
            XCTAssertEqual(meter.lit(share), lines[0].pace.filter { $0.time <= time }.count, "at \(time)")
        }
        XCTAssertEqual(meter.lit(1), meter.tokens.count)
        XCTAssertEqual(meter.progress(1), meter.tokens.map { _ in 1 })
        func time(_ work: () -> Void) -> Double {
            let from = Date()
            for _ in 0..<5000 { work() }
            return Date().timeIntervalSince(from) / 5000 * 1_000_000
        }
        var kept = 0
        let before = time { kept += LineProgress.litCount(tokens: LineProgress.tokens(lines[0].text), fraction: LineProgress.fraction(index: 0, in: lines, at: 13)) }
        let after = time { kept += LineMeter.of(lines[0].text).lit(clock.fraction(at: 13)) }
        print(String(format: "FRAME COST: %.1f µs weighing the line every time, %.2f µs weighed once (%ld)", before, after, kept))
    }

    func testSyllables() {
        for (word, count) in ["window": 2, "time": 1, "table": 2, "walked": 1, "wanted": 2, "beautiful": 3, "sky": 1, "123": 0] {
            XCTAssertEqual(WordPace.syllables(word), count, word)
        }
    }
}

final class SongNamesTests: XCTestCase {
    private func answer(_ songs: [(String, String, Double)]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["results": songs.map { ["trackName": $0.0, "artistName": $0.1, "trackTimeMillis": $0.2 * 1000] as [String: Any] }])
    }

    func testANameUsedAbroadIsFoundByTheLength() {
        let query = TrackQuery(title: "하늘 종이", artist: "가짜밴드", album: "", duration: 181)
        let names = AppleSongNames.pick(from: answer([("Paper Sky", "FAKE BAND", 181.4), ("Another", "FAKE BAND", 181.2)]), for: query, isVideo: false)
        XCTAssertEqual(names.map(\.title), ["Paper Sky"])
        XCTAssertEqual(names.first?.duration, 181)
    }

    func testAnotherLengthOrTheSameNameIsNotANewName() {
        let query = TrackQuery(title: "Paper Sky", artist: "가짜밴드", album: "", duration: 181)
        XCTAssertTrue(AppleSongNames.pick(from: answer([("Other", "Someone", 240)]), for: query, isVideo: false).isEmpty)
        XCTAssertTrue(AppleSongNames.pick(from: answer([("Paper Sky", "가짜밴드", 181)]), for: query, isVideo: false).isEmpty)
        // For a video the title has to be the same: its length says little.
        XCTAssertTrue(AppleSongNames.pick(from: answer([("Other", "Someone", 181)]), for: query, isVideo: true).isEmpty)
        XCTAssertEqual(AppleSongNames.pick(from: answer([("Paper Sky", "FAKE BAND", 170)]), for: query, isVideo: true).map(\.artist), ["FAKE BAND"])
        XCTAssertEqual(AppleSongNames.pick(from: answer([("Paper Sky", "FAKE BAND", 170)]), for: query, isVideo: true).first?.duration, 170, "the song's own length")
        XCTAssertTrue(AppleSongNames.pick(from: Data("nonsense".utf8), for: query, isVideo: false).isEmpty)
    }

    func testAVideoAsLongAsTheSongMayGoByALongerName() {
        let query = TrackQuery(title: "Paper Sky", artist: "Given Family", album: "", duration: 181)
        XCTAssertEqual(AppleSongNames.pick(from: answer([("Paper Sky Above", "Stage Family", 181.6)]), for: query, isVideo: true).map(\.artist), ["Stage Family"])
        XCTAssertTrue(AppleSongNames.pick(from: answer([("Paper Sky Above", "Stage Family", 190)]), for: query, isVideo: true).isEmpty)
    }

    /// The American store has a Chinese song under an English name; at home it has its own.
    func testTheNameASongHasAtHomeIsAskedFor() async {
        func song(_ title: String, _ artist: String, _ genre: String) -> Data {
            try! JSONSerialization.data(withJSONObject: ["results": [["trackId": 77, "primaryGenreName": genre, "trackName": title, "artistName": artist, "trackTimeMillis": 181_000] as [String: Any]]])
        }
        let abroad = song("Paper Sky", "Made Up", "Mandopop"), home = song("紙天空", "假名字", "華語流行樂"), western = song("Paper Sky", "Made Up", "Pop")
        let query = TrackQuery(title: "Paper Sky", artist: "Made Up", album: "", duration: 181)
        let names = await AppleSongNames { request in
            let url = request.url?.absoluteString ?? ""
            return url.contains("/lookup") ? (url.contains("id=77&country=tw") ? home : Data()) : abroad
        }.names(for: query, isVideo: false)
        XCTAssertEqual(names.map(\.title), ["紙天空"])
        XCTAssertEqual(names.map(\.artist), ["假名字"])
        let none = await AppleSongNames { request in
            XCTAssertFalse(request.url?.absoluteString.contains("/lookup") ?? true, "a western song has no other name at home")
            return western
        }.names(for: query, isVideo: false)
        XCTAssertTrue(none.isEmpty)
    }

    func testOnlyTheTitleAndArtistAreSent() throws {
        let query = TrackQuery(title: "Paper Sky (feat. Nobody)", artist: "Fake Band", album: "Secret Album", duration: 181, spotifyID: "abc")
        let url = try XCTUnwrap(AppleSongNames.request(for: query).url?.absoluteString.removingPercentEncoding)
        XCTAssertTrue(url.hasPrefix("https://itunes.apple.com/search?term=Fake Band Paper Sky&"), url)
        XCTAssertFalse(url.contains("Secret") || url.contains("abc") || url.contains("181"), url)
    }
}

final class WiderSearchTests: XCTestCase {
    func testKugouIsAlsoAskedForTheFirstArtistAndThePlainTitle() {
        let query = TrackQuery(title: "Paper Sky (feat. Nobody)", artist: "Ann & Ben", album: "", duration: 200)
        let words = KugouSource.keywords(for: query)
        XCTAssertEqual(words.first, "Ann & Ben - Paper Sky (feat. Nobody)")
        XCTAssertTrue(words.contains { $0.hasSuffix(" - Paper Sky") }, "\(words)")
    }

    func testACopyThatDoesNotSayItsLengthComesAfterOnesThatDo() {
        let found = Data("""
        {"status":200,"candidates":[{"id":"1","accesskey":"K","singer":"Band","song":"Night Song","duration":0,"score":90},
        {"id":"2","accesskey":"K","singer":"Band","song":"Night Song","duration":201000,"score":10}]}
        """.utf8)
        let picked = KugouSource.pick(KugouSource.parseSearch(found), for: TrackQuery(title: "Night Song", artist: "Band", album: "", duration: 200))
        XCTAssertEqual(picked.map(\.id), ["2", "1"])
    }

    func testBetterLyricsIsAskedWithoutTheAlbumFirst() async {
        let urls = Recorder()
        let source = BetterLyricsSource(fetch: { request in
            urls.add(request.url?.absoluteString ?? "")
            throw LyricsError.invalidResponse
        })
        _ = await source.find(TrackQuery(title: "Night Song", artist: "Band", album: "Moon", duration: 200))
        XCTAssertEqual(urls.all.count, 2)
        XCTAssertFalse(urls.all[0].contains("Moon"))
        XCTAssertTrue(urls.all[1].contains("Moon"))
    }
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [String] = []
    func add(_ url: String) { lock.lock(); urls.append(url); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return urls }
}
