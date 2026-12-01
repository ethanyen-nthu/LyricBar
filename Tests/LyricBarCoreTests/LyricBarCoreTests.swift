import XCTest
@testable import LyricBarCore

final class LRCParserTests: XCTestCase {
    func testParsesTimedLinesAndSkipsMetadata() {
        let lrc = "[ar:Someone]\n[ti:Song]\n[00:12.34] Hello\n[00:15.00]World\n"
        let lines = LRC.parse(lrc)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].text, "Hello")
        XCTAssertEqual(lines[0].time, 12.34, accuracy: 0.001)
        XCTAssertEqual(lines[1].text, "World")
        XCTAssertEqual(lines[1].time, 15.0, accuracy: 0.001)
        XCTAssertEqual(lines.map(\.id), [0, 1])
    }

    func testMultipleTimestampsOnOneLineAreSorted() {
        let lines = LRC.parse("[00:10.00][00:30.00]Chorus\n[00:20.00]Verse")
        XCTAssertEqual(lines.map(\.text), ["Chorus", "Verse", "Chorus"])
        XCTAssertEqual(lines.map(\.time), [10, 20, 30])
    }

    func testKeepsBlankTimedLinesAsGaps() {
        let lines = LRC.parse("[00:05.00]\n[00:06.00]x")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].text, "")
    }

    func testStripsEnhancedWordTags() {
        let lines = LRC.parse("[00:01.00]<00:01.00>Hel<00:01.50>lo")
        XCTAssertEqual(lines.first?.text, "Hello")
    }

    func testAcceptsCommaDecimalAndThreeDigitFractions() {
        XCTAssertEqual(LRC.parse("[00:12,50]a").first?.time ?? 0, 12.5, accuracy: 0.001)
        XCTAssertEqual(LRC.parse("[01:02.345]a").first?.time ?? 0, 62.345, accuracy: 0.001)
    }

    func testBracketedTextAfterTimestampIsKept() {
        XCTAssertEqual(LRC.parse("[00:10.00][Chorus]").first?.text, "[Chorus]")
    }

    func testEstimateSpreadsLinesAcrossDuration() {
        let lines = LRC.estimate(fromPlain: "a\n\nb\nc\nd", duration: 100)
        XCTAssertEqual(lines.map(\.text), ["a", "b", "c", "d"])
        XCTAssertEqual(lines.first?.time ?? -1, 5, accuracy: 0.001)
        XCTAssertTrue((lines.last?.time ?? 0) < 100)
        XCTAssertTrue(LRC.estimate(fromPlain: "a", duration: 0).isEmpty)
    }
}

final class LyricSyncTests: XCTestCase {
    private let lines = [
        LyricLine(id: 0, time: 5, text: "a"),
        LyricLine(id: 1, time: 10, text: "b"),
        LyricLine(id: 2, time: 15, text: "c"),
    ]

    func testIndexLookup() {
        XCTAssertNil(LyricSync.currentIndex(in: lines, at: 0))
        XCTAssertNil(LyricSync.currentIndex(in: lines, at: 4.99))
        XCTAssertEqual(LyricSync.currentIndex(in: lines, at: 5), 0)
        XCTAssertEqual(LyricSync.currentIndex(in: lines, at: 9.9), 0)
        XCTAssertEqual(LyricSync.currentIndex(in: lines, at: 10), 1)
        XCTAssertEqual(LyricSync.currentIndex(in: lines, at: 999), 2)
        XCTAssertNil(LyricSync.currentIndex(in: [], at: 10))
    }
}

final class LyricsProviderTests: XCTestCase {
    private func record(id: Int, duration: Double?, synced: String?, plain: String? = "x") -> LRCLIBRecord {
        let json: [String: Any?] = [
            "id": id, "trackName": "t", "artistName": "a", "albumName": "al",
            "duration": duration, "instrumental": false, "plainLyrics": plain, "syncedLyrics": synced,
        ]
        let data = try! JSONSerialization.data(withJSONObject: json.compactMapValues { $0 })
        return try! JSONDecoder().decode(LRCLIBRecord.self, from: data)
    }

    func testCleanedQueryStripsDecorations() {
        let q = TrackQuery(title: "Song (feat. Guest) - Remastered 2011", artist: "Main, Guest", album: "Al", duration: 200)
        let c = q.cleaned()
        XCTAssertEqual(c.title, "Song")
        XCTAssertEqual(c.artist, "Main")
        XCTAssertEqual(TrackQuery(title: "A & B", artist: "X & Y", album: "", duration: 1).cleaned().artist, "X")
    }

    func testPickBestPrefersSyncedWithinTolerance() {
        let q = TrackQuery(title: "t", artist: "a", album: "", duration: 200)
        let plainClose = record(id: 1, duration: 200, synced: nil)
        let syncedFar = record(id: 2, duration: 203, synced: "[00:01.00]x")
        let wrong = record(id: 3, duration: 260, synced: "[00:01.00]x")
        let best = LyricsProvider.pickBest([plainClose, syncedFar, wrong], for: q)
        XCTAssertEqual(best?.id, 2)
        XCTAssertNil(LyricsProvider.pickBest([wrong], for: q))
    }

    func testLyricsMakeRespectsUnsyncedSetting() {
        let plainOnly = record(id: 1, duration: 100, synced: nil, plain: "one\ntwo")
        XCTAssertNil(Lyrics.make(from: plainOnly, duration: 100, allowUnsynced: false))
        XCTAssertEqual(Lyrics.make(from: plainOnly, duration: 100, allowUnsynced: true)?.kind, .estimated)
        let synced = record(id: 2, duration: 100, synced: "[00:01.00]one")
        XCTAssertEqual(Lyrics.make(from: synced, duration: 100, allowUnsynced: false)?.kind, .synced)
    }
}

final class RomanizerTests: XCTestCase {
    func testLeavesLatinTextAlone() {
        XCTAssertNil(Romanizer.romanize("hello world"))
        XCTAssertNil(Romanizer.romanize("café déjà vu"))
        XCTAssertNil(Romanizer.romanize("it’s “fine” — really"))
    }

    func testTransliteratesOtherScripts() {
        XCTAssertNotNil(Romanizer.romanize("こんにちは"))
        XCTAssertNotNil(Romanizer.romanize("привет"))
    }
}

final class CacheTests: XCTestCase {
    func testRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lyricbar-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = LyricsCache(directory: dir)
        let json = #"{"id":7,"trackName":"t","artistName":"a","syncedLyrics":"[00:01.00]hi"}"#
        let record = try JSONDecoder().decode(LRCLIBRecord.self, from: Data(json.utf8))
        cache.save(record, key: "spotify:track:abc123")
        XCTAssertEqual(cache.load(key: "spotify:track:abc123"), record)
        cache.remove(key: "spotify:track:abc123")
        XCTAssertNil(cache.load(key: "spotify:track:abc123"))
    }
}
