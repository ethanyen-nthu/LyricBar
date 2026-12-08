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
    private func record(
        id: Int, duration: Double?, synced: String?, plain: String? = "x",
        title: String = "t", artist: String = "a"
    ) -> LRCLIBRecord {
        let json: [String: Any?] = [
            "id": id, "trackName": title, "artistName": artist, "albumName": "al",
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

    func testCleanedQueryHandlesFullWidthBracketsAndSeparators() {
        let zh = TrackQuery(title: "愛很簡單（電視劇《某劇》插曲）", artist: "周杰倫、阿信", album: "", duration: 200).cleaned()
        XCTAssertEqual(zh.title, "愛很簡單")
        XCTAssertEqual(zh.artist, "周杰倫")
        XCTAssertEqual(TrackQuery(title: "x", artist: "AC/DC", album: "", duration: 1).cleaned().artist, "AC/DC")
        XCTAssertEqual(TrackQuery(title: "x", artist: "A feat. B", album: "", duration: 1).cleaned().artist, "A")
    }

    func testScriptVariantsAreEmptyForLatinText() {
        XCTAssertTrue(TrackQuery(title: "Hello", artist: "Adele", album: "", duration: 200).scriptVariants().isEmpty)
    }

    func testMatchKeyIgnoresCaseSpacesPunctuationAndBrackets() {
        XCTAssertEqual(ChineseScript.matchKey("Song (Live)!"), ChineseScript.matchKey("  song "))
        XCTAssertNotEqual(ChineseScript.matchKey("Song"), ChineseScript.matchKey("Other"))
    }

    func testSameRecordingNeedsMatchingTitleAndLength() {
        let q = TrackQuery(title: "Song", artist: "Main", album: "", duration: 200)
        let sameArtist = record(id: 1, duration: 202, synced: "[00:01.00]x", title: "Song (Live)", artist: "Main")
        let otherArtistClose = record(id: 2, duration: 200.5, synced: "[00:01.00]x", title: "Song", artist: "Someone Else")
        let otherArtistFar = record(id: 3, duration: 203, synced: "[00:01.00]x", title: "Song", artist: "Someone Else")
        let otherTitle = record(id: 4, duration: 200, synced: "[00:01.00]x", title: "Different", artist: "Main")

        XCTAssertEqual(LyricsProvider.pickSameRecording([otherTitle, sameArtist], for: q)?.id, 1)
        // A different artist is only trusted when the length agrees almost exactly.
        XCTAssertEqual(LyricsProvider.pickSameRecording([otherArtistClose], for: q)?.id, 2)
        XCTAssertNil(LyricsProvider.pickSameRecording([otherArtistFar, otherTitle], for: q))
        XCTAssertNil(LyricsProvider.pickSameRecording([sameArtist], for: TrackQuery(title: "Song", artist: "Main", album: "", duration: 0)))
    }

#if os(macOS)
    func testTraditionalAndSimplifiedTitlesMatch() {
        XCTAssertEqual(ChineseScript.matchKey("說好不哭 (with 五月天阿信)"), ChineseScript.matchKey("说好不哭"))
        XCTAssertEqual(ChineseScript.convert("說好不哭", .toSimplified), "说好不哭")
        XCTAssertEqual(ChineseScript.convert("说好不哭", .toTraditional), "說好不哭")
        let variants = TrackQuery(title: "說好不哭", artist: "周杰倫", album: "", duration: 222).scriptVariants()
        XCTAssertTrue(variants.contains { $0.title == "说好不哭" && $0.artist == "周杰伦" })
    }

    func testSameRecordingAcceptsTheOtherScript() {
        let q = TrackQuery(title: "說好不哭", artist: "周杰倫", album: "", duration: 222)
        let simplified = record(id: 1, duration: 221, synced: "[00:01.00]x", title: "说好不哭 (with 五月天阿信)", artist: "周杰伦")
        XCTAssertEqual(LyricsProvider.pickSameRecording([simplified], for: q)?.id, 1)
    }
#endif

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


final class UpdateTests: XCTestCase {
    func testVersionsCompareNumerically() throws {
        XCTAssertLessThan(try XCTUnwrap(AppVersion("0.9.0")), try XCTUnwrap(AppVersion("0.10.0")))
        XCTAssertLessThan(try XCTUnwrap(AppVersion("0.2.1")), try XCTUnwrap(AppVersion("v0.2.2")))
        XCTAssertEqual(AppVersion("1.0"), AppVersion("1.0.0"))
        XCTAssertGreaterThan(try XCTUnwrap(AppVersion("1.0.1")), try XCTUnwrap(AppVersion("1.0")))
    }

    func testVersionParsingRejectsNonVersions() {
        XCTAssertNil(AppVersion("dev"))
        XCTAssertNil(AppVersion(""))
        XCTAssertNil(AppVersion("1.x"))
        XCTAssertEqual(AppVersion("v2.3.4-beta")?.description, "2.3.4")
    }

    private func release(tag: String, assets: String = #"[{"name":"LyricBar-9.9.9.zip","size":10,"browser_download_url":"https://example.com/LyricBar-9.9.9.zip"},{"name":"LyricBar-9.9.9.dmg","size":20,"browser_download_url":"https://example.com/x.dmg"}]"#, extra: String = "") throws -> GitHubRelease {
        let json = #"{"tag_name":"\#(tag)","name":"x","body":"notes","assets":\#(assets)\#(extra)}"#
        return try JSONDecoder().decode(GitHubRelease.self, from: Data(json.utf8))
    }

    func testFindsNewerReleaseAndItsZip() throws {
        let r = try release(tag: "v0.3.0")
        let found = UpdateCheck.newer(than: "0.2.1", release: r)
        XCTAssertNotNil(found)
        XCTAssertEqual(found?.zipAsset?.name, "LyricBar-9.9.9.zip")
    }

    func testNoUpdateWhenCurrentOrNewer() throws {
        XCTAssertNil(UpdateCheck.newer(than: "0.3.0", release: try release(tag: "v0.3.0")))
        XCTAssertNil(UpdateCheck.newer(than: "1.0.0", release: try release(tag: "v0.3.0")))
    }

    func testNoUpdateForDevBuildsDraftsPrereleasesOrMissingZip() throws {
        XCTAssertNil(UpdateCheck.newer(than: "dev", release: try release(tag: "v9.0.0")))
        XCTAssertNil(UpdateCheck.newer(than: "0.1.0", release: try release(tag: "v9.0.0", extra: #","prerelease":true"#)))
        XCTAssertNil(UpdateCheck.newer(than: "0.1.0", release: try release(tag: "v9.0.0", extra: #","draft":true"#)))
        XCTAssertNil(UpdateCheck.newer(than: "0.1.0", release: try release(tag: "v9.0.0", assets: "[]")))
    }
}


#if os(macOS)
final class AppSwapTests: XCTestCase {
    private func makeApp(at url: URL, marker: String) throws {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try marker.write(to: contents.appendingPathComponent("marker.txt"), atomically: true, encoding: .utf8)
    }

    private func marker(of app: URL) -> String? {
        try? String(contentsOf: app.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
    }

    private func runScript(source: URL, destination: URL, cleanup: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // PID 999999 doesn't exist, so the script doesn't wait. The opener is stubbed out.
        process.arguments = ["-c", AppSwap.script, "sh", "999999", source.path, destination.path, cleanup.path]
        process.environment = ["LYRICBAR_OPEN": "/usr/bin/true", "PATH": "/usr/bin:/bin"]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testReplacesOldAppAndCleansUp() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let work = root.appendingPathComponent("work")
        let source = work.appendingPathComponent("LyricBar.app")
        let destination = root.appendingPathComponent("Applications/LyricBar.app")
        try makeApp(at: source, marker: "new")
        try makeApp(at: destination, marker: "old")

        try runScript(source: source, destination: destination, cleanup: work)

        XCTAssertEqual(marker(of: destination), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path + ".new"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.path))
    }

    func testInstallsWhenNothingIsThereYet() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("LyricBar.app")
        let destination = root.appendingPathComponent("Applications/LyricBar.app")
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try makeApp(at: source, marker: "new")

        try runScript(source: source, destination: destination, cleanup: root.appendingPathComponent("nothing"))

        XCTAssertEqual(marker(of: destination), "new")
    }

    func testKeepsOldAppWhenTheNewOneCannotBeCopied() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("Applications/LyricBar.app")
        try makeApp(at: destination, marker: "old")

        try runScript(source: root.appendingPathComponent("missing.app"), destination: destination, cleanup: root.appendingPathComponent("nothing"))

        XCTAssertEqual(marker(of: destination), "old")
    }
}
#endif

final class LinePairTests: XCTestCase {
    private let texts = ["one", "two", "three"]

    func testNoLinesGivesNothing() {
        XCTAssertNil(LinePair.make(texts: [], current: nil))
        XCTAssertNil(LinePair.make(texts: [], current: 0))
    }

    func testBeforeTheFirstLineTheFirstWaitsOnTheLeft() {
        XCTAssertEqual(LinePair.make(texts: texts, current: nil),
                       LinePair(left: "one", right: "", focus: .neither))
    }

    func testEvenLinesAreOnTheLeftWithTheNextOnTheRight() {
        XCTAssertEqual(LinePair.make(texts: texts, current: 0),
                       LinePair(left: "one", right: "two", focus: .left))
    }

    func testOddLinesAreOnTheRightAndTheLeftGetsTheLineAfterNext() {
        XCTAssertEqual(LinePair.make(texts: texts, current: 1),
                       LinePair(left: "three", right: "two", focus: .right))
    }

    func testTheLastLineHasNothingAfterIt() {
        XCTAssertEqual(LinePair.make(texts: texts, current: 2),
                       LinePair(left: "three", right: "", focus: .left))
        XCTAssertEqual(LinePair.make(texts: ["a", "b"], current: 1),
                       LinePair(left: "", right: "b", focus: .right))
    }

    func testAnEmptyLineBeingSungShowsAsANoteButAnEmptyNextLineStaysEmpty() {
        XCTAssertEqual(LinePair.make(texts: ["a", "", "c"], current: 1)?.right, "\u{266A}")
        XCTAssertEqual(LinePair.make(texts: ["a", "", "c"], current: 0)?.right, "")
    }

    func testTheHighlightAlwaysMovesOntoALineThatWasAlreadyOnScreen() {
        // Moving on never changes the line the highlight lands on; only the other side
        // (the one just sung) gets a new line.
        let all = texts + ["four", "five"]
        var previous = LinePair.make(texts: all, current: 0)!
        for index in 1..<all.count {
            let next = LinePair.make(texts: all, current: index)!
            if next.focus == .left { XCTAssertEqual(previous.left, next.left, "line \(index)") }
            if next.focus == .right { XCTAssertEqual(previous.right, next.right, "line \(index)") }
            previous = next
        }
    }
}

// MARK: - Lookup behaviour

private struct StubSource: LyricsSource {
    var getResult: Result<LRCLIBRecord?, Error> = .success(nil)
    var searchResult: Result<[LRCLIBRecord], Error> = .success([])

    func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { try getResult.get() }
    func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] { try searchResult.get() }
}

private func makeRecord(
    id: Int, duration: Double? = 259, synced: String? = nil, plain: String? = nil, instrumental: Bool = false,
    artist: String = "Band"
) -> LRCLIBRecord {
    let json: [String: Any?] = [
        "id": id, "trackName": "Night Song", "artistName": artist, "albumName": "Al",
        "duration": duration, "instrumental": instrumental, "plainLyrics": plain, "syncedLyrics": synced,
    ]
    let data = try! JSONSerialization.data(withJSONObject: json.compactMapValues { $0 })
    return try! JSONDecoder().decode(LRCLIBRecord.self, from: data)
}

final class LookupTests: XCTestCase {
    private let query = TrackQuery(title: "Night Song", artist: "Band", album: "Al", duration: 259)
    private let timed = "[00:01.00]one\n[00:05.00]two"

    func testSameSongSixSecondsLongerIsAcceptedAsANearMatch() async throws {
        let longer = makeRecord(id: 7, duration: 265, synced: timed)
        let source = StubSource(searchResult: .success([longer]))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertEqual(result.record?.id, 7)
        XCTAssertTrue(result.trace.contains { $0.contains("near match") })
    }

    func testAnExtendedOrLiveVersionIsNotAcceptedAsANearMatch() async throws {
        let extended = makeRecord(id: 8, duration: 375, synced: timed)
        let sixteenOff = makeRecord(id: 9, duration: 275, synced: timed)
        let source = StubSource(searchResult: .success([extended, sixteenOff]))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertNil(result.record)
    }

    func testNearMatchNeedsTheSameArtist() async throws {
        let other = makeRecord(id: 10, duration: 265, synced: timed, artist: "Someone Else")
        let source = StubSource(searchResult: .success([other]))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertNil(result.record)
    }

    func testClosestNearMatchWins() async throws {
        let six = makeRecord(id: 11, duration: 265, synced: timed)
        let three = makeRecord(id: 12, duration: 262, synced: timed)
        let picked = LyricsProvider.pickLoose([six, three], for: query)
        XCTAssertEqual(picked?.id, 12)
    }

    func testTimedNearMatchBeatsTextOnlyCopyOfTheRightLength() async throws {
        let plain = makeRecord(id: 13, plain: "one\ntwo")
        let longer = makeRecord(id: 14, duration: 265, synced: timed)
        let source = StubSource(getResult: .success(plain), searchResult: .success([plain, longer]))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertEqual(result.record?.id, 14)
    }

    func testTimedCopyBeatsTheUntimedOneThatTheExactLookupReturns() async throws {
        let untimed = makeRecord(id: 1, plain: "one\ntwo")
        let good = makeRecord(id: 2, synced: timed, plain: "one\ntwo")
        let farAway = makeRecord(id: 3, duration: 275, synced: timed, plain: "one\ntwo")
        let source = StubSource(getResult: .success(untimed), searchResult: .success([untimed, good, farAway]))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertEqual(result.record?.id, 2)
        XCTAssertNil(result.failure)
    }

    func testKeepsTheUntimedRecordWhenNoTimedCopyExists() async throws {
        let untimed = makeRecord(id: 1, plain: "one\ntwo")
        let source = StubSource(getResult: .success(untimed), searchResult: .success([untimed]))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertEqual(result.record?.id, 1)
        XCTAssertNil(result.failure)
    }

    func testACopyOfTheRightLengthIsUsedWithoutLookingFurther() async throws {
        let exact = makeRecord(id: 1, duration: 259.4, synced: timed)
        // A failing search proves it is never asked: the exact copy is returned at once.
        let source = StubSource(getResult: .success(exact), searchResult: .failure(LyricsError.http(503)))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertEqual(result.record?.id, 1)
        XCTAssertNil(result.failure)
    }

    func testAnotherUploadOfTheRightLengthBeatsACopyTwoSecondsOff() async throws {
        let twoOff = makeRecord(id: 1, duration: 261, synced: timed)
        let exact = makeRecord(id: 2, duration: 259.2, synced: timed)
        let source = StubSource(getResult: .success(twoOff), searchResult: .success([twoOff, exact]))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertEqual(result.record?.id, 2)
        XCTAssertTrue(result.trace.contains { $0.contains("closer in length") })
    }

    func testACopyTwoSecondsOffIsKeptWhenNothingIsCloser() async throws {
        let twoOff = makeRecord(id: 1, duration: 261, synced: timed)
        let slightlyCloser = makeRecord(id: 2, duration: 260.8, synced: timed)
        let source = StubSource(getResult: .success(twoOff), searchResult: .success([twoOff, slightlyCloser]))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertEqual(result.record?.id, 1)
    }

    func testACopyTwoSecondsOffIsKeptWhenTheSearchFails() async throws {
        let twoOff = makeRecord(id: 1, duration: 261, synced: timed)
        let source = StubSource(getResult: .success(twoOff), searchResult: .failure(LyricsError.http(503)))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertEqual(result.record?.id, 1)
        XCTAssertNil(result.failure)
    }

    func testOneFailedRequestDoesNotEndTheLookup() async throws {
        let good = makeRecord(id: 2, synced: timed, plain: "x")
        let source = StubSource(getResult: .failure(LyricsError.http(503)), searchResult: .success([good]))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertEqual(result.record?.id, 2)
        XCTAssertNil(result.failure)
        XCTAssertTrue(result.trace.contains { $0.contains("failed") })
    }

    func testTwoFailuresEndItAndAreReportedAsAFailureNotAMiss() async throws {
        let source = StubSource(getResult: .failure(LyricsError.http(503)), searchResult: .failure(LyricsError.http(503)))
        let provider = LyricsProvider(client: source)
        let result = try await provider.lookup(query)
        XCTAssertNil(result.record)
        XCTAssertNotNil(result.failure)
        do {
            _ = try await provider.fetch(query)
            XCTFail("fetch should throw when the server could not be asked")
        } catch {
            XCTAssertTrue(error is LyricsError)
        }
    }

    func testAnEmptyAnswerIsAMissAndNotAFailure() async throws {
        let result = try await LyricsProvider(client: StubSource()).lookup(query)
        XCTAssertNil(result.record)
        XCTAssertNil(result.failure)
        XCTAssertFalse(result.trace.isEmpty)
    }

    func testAnInstrumentalFlagLosesToRealLyrics() async throws {
        let flagged = makeRecord(id: 1, instrumental: true)
        let words = makeRecord(id: 2, plain: "one\ntwo")
        let source = StubSource(getResult: .success(flagged), searchResult: .success([words]))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertEqual(result.record?.id, 2)
    }

    func testAGenuinelyInstrumentalSongIsKept() async throws {
        let flagged = makeRecord(id: 1, instrumental: true)
        let source = StubSource(getResult: .success(flagged), searchResult: .success([]))
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertEqual(result.record?.id, 1)
        XCTAssertEqual(Lyrics.make(from: flagged, duration: 259, allowUnsynced: true)?.isInstrumental, true)
    }

    func testWordsWinOverAStrayInstrumentalFlag() {
        let both = makeRecord(id: 1, synced: timed, plain: "one\ntwo", instrumental: true)
        let lyrics = Lyrics.make(from: both, duration: 259, allowUnsynced: false)
        XCTAssertEqual(lyrics?.isInstrumental, false)
        XCTAssertEqual(lyrics?.lines.count, 2)
    }

    func testColonBeforeTheFractionIsUnderstood() {
        let lines = LRC.parse("[01:02:50]hello")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first?.time ?? 0, 62.5, accuracy: 0.001)
        XCTAssertTrue(LRC.parse("[ti:Song: Part 2]\n[ar:Someone]").isEmpty)
    }
}

final class CacheStalenessTests: XCTestCase {
    private func freshCache() -> (LyricsCache, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lyricbar-test-\(UUID().uuidString)")
        return (LyricsCache(directory: dir), dir)
    }

    func testUntimedRecordsGoStaleButTimedOnesNever() {
        let (cache, dir) = freshCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let untimed = makeRecord(id: 1, plain: "one")
        let timed = makeRecord(id: 2, synced: "[00:01.00]one", plain: "one")
        cache.save(untimed, key: "a")
        cache.save(timed, key: "b")
        let week: TimeInterval = 7 * 24 * 3600
        XCTAssertFalse(cache.isStale(key: "a", record: untimed, maxAge: week))
        XCTAssertTrue(cache.isStale(key: "a", record: untimed, maxAge: week, now: Date().addingTimeInterval(week + 60)))
        XCTAssertFalse(cache.isStale(key: "b", record: timed, maxAge: week, now: Date().addingTimeInterval(week * 10)))
    }

    func testRemoveUnsyncedKeepsTimedRecords() {
        let (cache, dir) = freshCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        cache.save(makeRecord(id: 1, plain: "one"), key: "a")
        cache.save(makeRecord(id: 2, instrumental: true), key: "b")
        cache.save(makeRecord(id: 3, synced: "[00:01.00]one", plain: "one"), key: "c")
        XCTAssertEqual(cache.removeUnsynced(), 2)
        XCTAssertNil(cache.load(key: "a"))
        XCTAssertNil(cache.load(key: "b"))
        XCTAssertNotNil(cache.load(key: "c"))
    }
}

final class LocalizationTests: XCTestCase {
    private func placeholders(_ text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "%[+\\-0-9.]*[@dfs]")
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }

    func testNoEnglishTextIsTranslatedTwice() {
        let keys = TraditionalChineseStrings.pairs.map { $0.0 }
        XCTAssertEqual(keys.count, Set(keys).count, "Duplicate keys in the table")
    }

    func testEveryTranslationKeepsItsPlaceholders() {
        for (english, chinese) in TraditionalChineseStrings.pairs {
            XCTAssertEqual(placeholders(english), placeholders(chinese), "Placeholders differ for: \(english)")
            XCTAssertFalse(chinese.trimmingCharacters(in: .whitespaces).isEmpty, "Empty translation for: \(english)")
        }
    }

    func testTranslatorFollowsTheChosenLanguage() {
        let translator = Translator()
        translator.setLanguage(.english)
        XCTAssertEqual(translator.tr("Settings…"), "Settings…")
        translator.setLanguage(.traditionalChinese)
        XCTAssertEqual(translator.tr("Settings…"), "設定…")
        translator.setLanguage(.simplifiedChinese)
        XCTAssertEqual(translator.tr("Settings…"), "设置…")
    }

    func testMissingTranslationFallsBackToEnglish() {
        let translator = Translator()
        translator.setLanguage(.traditionalChinese)
        XCTAssertEqual(translator.tr("A sentence nobody has translated"), "A sentence nobody has translated")
    }

    func testSimplifiedUsesMainlandWords() {
        XCTAssertEqual(Translator.toSimplified("允許存取 Spotify 的選單列圖示"), "允许访问 Spotify 的菜单栏图标")
        XCTAssertEqual(Translator.toSimplified("把 LyricBar 移到「應用程式」資料夾"), "把 LyricBar 移到「应用程序」文件夹")
        XCTAssertEqual(Translator.toSimplified("快速鍵"), "快捷键")
        XCTAssertEqual(Translator.toSimplified("結束 LyricBar"), "退出 LyricBar")
        XCTAssertEqual(Translator.toSimplified("螢幕頂端的瀏海"), "屏幕顶端的刘海")
        XCTAssertEqual(Translator.toSimplified("清除快取"), "清除缓存")
        XCTAssertEqual(Translator.toSimplified("頂部列的版面配置"), "顶部栏的布局")
        XCTAssertEqual(Translator.toSimplified("自訂"), "自定义")
        XCTAssertEqual(Translator.toSimplified("與浮動視窗共用"), "与浮动窗口共享")
    }

    func testSimplifiedKeepsPlaceholdersAndLatinText() {
        let translator = Translator()
        translator.setLanguage(.simplifiedChinese)
        let text = translator.tr("Lyrics offset %+.1f s")
        XCTAssertTrue(text.contains("%+.1f"))
        XCTAssertEqual(translator.tr("Finder"), "Finder")
    }

    func testSystemLanguageResolution() {
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["zh-Hant-TW", "en-US"]), .traditionalChinese)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["zh-TW"]), .traditionalChinese)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["zh-HK"]), .traditionalChinese)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["zh-Hans-CN"]), .simplifiedChinese)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["zh-CN"]), .simplifiedChinese)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["ja-JP", "zh-Hant-TW"]), .traditionalChinese)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["ja-JP", "ko-KR"]), .english)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["fr-FR", "en-GB"]), .english)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: []), .english)
        XCTAssertEqual(UILanguage.resolve(.simplifiedChinese, preferred: ["en-US"]), .simplifiedChinese)
    }
}

final class MenuTitleTests: XCTestCase {
    func testShortTextIsLeftAlone() {
        XCTAssertEqual(MenuTitle.shorten("Hello", to: 10), "Hello")
        XCTAssertEqual(MenuTitle.shorten("Hello", to: 5), "Hello")
    }

    func testLongTextEndsInAnEllipsisWithinTheLimit() {
        let shown = MenuTitle.shorten("Every light along the avenue", to: 12)
        XCTAssertEqual(shown, "Every light…")
        XCTAssertLessThanOrEqual(shown.count, 12)
    }

    func testTrailingSpaceIsNotLeftBeforeTheEllipsis() {
        XCTAssertEqual(MenuTitle.shorten("Hello world", to: 7), "Hello…")
    }

    func testWholeCharactersAreKept() {
        // Each of these is one character, whatever its size in bytes.
        let shown = MenuTitle.shorten("天色烏陰驚惶孤單強欲喘袂過氣", to: 6)
        XCTAssertEqual(shown, "天色烏陰驚…")
    }

    func testTinyLimits() {
        XCTAssertEqual(MenuTitle.shorten("Hello", to: 1), "…")
        XCTAssertEqual(MenuTitle.shorten("Hello", to: 0), "")
    }
}

final class LyricLeadTests: XCTestCase {
    private let lines = [
        LyricLine(id: 0, time: 10, text: "a"),
        LyricLine(id: 1, time: 20, text: "b"),
    ]

    func testTheLeadIsPartOfTheOffsetAndPullsLinesEarlier() {
        XCTAssertEqual(LyricSync.offset(global: 0, track: 0, lead: 0.3), -0.3, accuracy: 0.0001)
        XCTAssertEqual(LyricSync.offset(global: 0.5, track: 0.2, lead: 0.3), 0.4, accuracy: 0.0001)
        XCTAssertEqual(LyricSync.offset(global: 0, track: 0, lead: 0), 0, accuracy: 0.0001)
    }

    func testALeadStartsALineSooner() {
        let offset = LyricSync.offset(global: 0, track: 0, lead: 0.3)
        // The controller looks up `position - offset`.
        XCTAssertEqual(LyricSync.currentIndex(in: lines, at: 9.8 - offset), 0)
        XCTAssertNil(LyricSync.currentIndex(in: lines, at: 9.6 - offset))
        // With no lead the same moment is still before the first line.
        XCTAssertNil(LyricSync.currentIndex(in: lines, at: 9.8))
    }
}

final class RetryPolicyTests: XCTestCase {
    func testWaitsLongerAfterEachFailureButNeverMoreThanAMinute() {
        XCTAssertEqual(RetryPolicy.delay(afterFailures: 0), 3)
        XCTAssertEqual(RetryPolicy.delay(afterFailures: 1), 6)
        XCTAssertEqual(RetryPolicy.delay(afterFailures: 2), 12)
        XCTAssertEqual(RetryPolicy.delay(afterFailures: 3), 24)
        XCTAssertEqual(RetryPolicy.delay(afterFailures: 4), 48)
        XCTAssertEqual(RetryPolicy.delay(afterFailures: 50), 48)
    }

    func testNegativeCountsAreTreatedAsNoFailures() {
        XCTAssertEqual(RetryPolicy.delay(afterFailures: -3), 3)
    }
}
