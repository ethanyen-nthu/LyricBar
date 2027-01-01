// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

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
        // An artist spelled in another script is only trusted when the length agrees almost exactly.
        let otherScript = record(id: 5, duration: 200.5, synced: "[00:01.00]x", title: "Song", artist: "周興哲")
        XCTAssertEqual(LyricsProvider.pickSameRecording([otherScript], for: q)?.id, 5)
        // Another name in the same letters is another person's song, unless the title is too long to be a coincidence.
        XCTAssertNil(LyricsProvider.pickSameRecording([otherArtistClose], for: q))
        let cover = record(id: 6, duration: 200.5, synced: "[00:01.00]x", title: "Paper boats on the river", artist: "Someone Else")
        XCTAssertEqual(LyricsProvider.pickSameRecording([cover], for: TrackQuery(title: "Paper boats on the river", artist: "Main", album: "", duration: 200))?.id, 6)
        XCTAssertFalse(LyricsProvider.plainlySomeoneElse("The Main Band", "Main"))
        XCTAssertFalse(LyricsProvider.plainlySomeoneElse("Beyoncé", "BEYONCE"))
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

    private func runScript(source: URL, destination: URL, cleanup: URL, log: URL? = nil, state: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // PID 999999 doesn't exist, so the script doesn't wait. The opener is stubbed out.
        process.arguments = ["-c", AppSwap.script, "sh", "999999", source.path, destination.path, cleanup.path, log?.path ?? "", state?.path ?? ""]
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

    func testSaysOkOrFailedAndLogsWhy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("Applications/LyricBar.app")
        let source = root.appendingPathComponent("work/LyricBar.app")
        let log = root.appendingPathComponent("logs/update.log")
        let state = root.appendingPathComponent("support/LyricBar/update-result")
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try makeApp(at: destination, marker: "old")

        try runScript(source: root.appendingPathComponent("missing.app"), destination: destination, cleanup: root.appendingPathComponent("nothing"), log: log, state: state)
        XCTAssertEqual(try String(contentsOf: state, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), "failed")
        XCTAssertTrue((try String(contentsOf: log, encoding: .utf8)).contains("could not copy the new app"))
        XCTAssertEqual(marker(of: destination), "old")

        try makeApp(at: source, marker: "new")
        try runScript(source: source, destination: destination, cleanup: root.appendingPathComponent("nothing"), log: log, state: state)
        XCTAssertEqual(try String(contentsOf: state, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), "ok")
        XCTAssertEqual(marker(of: destination), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path + ".old"))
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

extension InterfaceText {
    /// What the app has in itself.
    static let ofTheApp: String = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return (try? String(contentsOf: root.appendingPathComponent("Resources/strings.tsv"), encoding: .utf8)) ?? ""
    }()
}

final class LocalizationTests: XCTestCase {
    private func placeholders(_ text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "%[+\\-0-9.]*[@dfs]")
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }

    override class func setUp() { Translator.source = { InterfaceText.ofTheApp } }

    func testEveryLineOfTheTableIsWhole() {
        let text = InterfaceText(InterfaceText.ofTheApp)
        XCTAssertEqual(text.faults, [])
        XCTAssertGreaterThan(text.chinese.count, 900)
        XCTAssertEqual(InterfaceText("English\tA\tB\tC\nYes\t是\tはい\t예\nNo\t否\nYes\t對\tはい\t예").faults, ["No\t否", "Yes\t對\tはい\t예"])
    }

    func testEveryTranslationKeepsItsPlaceholders() {
        for (english, chinese) in InterfaceText(InterfaceText.ofTheApp).chinese {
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
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["ja-JP", "zh-Hant-TW"]), .japanese)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["fr-FR", "zh-Hant-TW"]), .traditionalChinese)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["ko-KR", "ja-JP"]), .korean)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["fr-FR", "de-DE"]), .english)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["fr-FR", "en-GB"]), .english)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: []), .english)
        XCTAssertEqual(UILanguage.resolve(.simplifiedChinese, preferred: ["en-US"]), .simplifiedChinese)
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

// MARK: - Checksums, imports, misses, NetEase, top bar

final class ChecksumTests: XCTestCase {
    private let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    func testReadsGitHubsDigestFieldInAnyCase() {
        XCTAssertEqual(Checksum.parseDigest("sha256:" + abc), abc)
        XCTAssertEqual(Checksum.parseDigest("SHA256:" + abc.uppercased()), abc)
    }

    func testIgnoresDigestsThatAreNotSHA256OrNotValid() {
        XCTAssertNil(Checksum.parseDigest(nil))
        XCTAssertNil(Checksum.parseDigest("sha1:" + String(abc.prefix(40))))
        XCTAssertNil(Checksum.parseDigest("sha256:1234"))
        XCTAssertNil(Checksum.parseDigest("sha256:" + String(repeating: "z", count: 64)))
        XCTAssertNil(Checksum.parseDigest(abc))
    }

    func testReadsAShasumFileWithOrWithoutTheFileName() {
        XCTAssertEqual(Checksum.parseSumFile("\(abc)  LyricBar-0.5.5.zip\n"), abc)
        XCTAssertEqual(Checksum.parseSumFile(abc.uppercased()), abc)
        XCTAssertNil(Checksum.parseSumFile(""))
        XCTAssertNil(Checksum.parseSumFile("not a checksum  file.zip"))
    }

    func testHashesAFileTheWayShasumDoes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lyricbar-sum-\(UUID().uuidString)")
        try Data("abc".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try Checksum.sha256(ofFileAt: url), abc)
    }

    func testAReleaseFindsTheChecksumBesideItsZip() throws {
        let json = """
        {"tag_name":"v0.5.5","assets":[
          {"name":"LyricBar-0.5.5.dmg","size":1,"browser_download_url":"https://example.com/a.dmg"},
          {"name":"LyricBar-0.5.5.zip","size":1,"browser_download_url":"https://example.com/a.zip","digest":"sha256:\(abc)"},
          {"name":"LyricBar-0.5.5.zip.sha256","size":90,"browser_download_url":"https://example.com/a.zip.sha256"}
        ]}
        """
        let release = try JSONDecoder().decode(GitHubRelease.self, from: Data(json.utf8))
        XCTAssertEqual(release.zipAsset?.name, "LyricBar-0.5.5.zip")
        XCTAssertEqual(Checksum.parseDigest(release.zipAsset?.digest), abc)
        XCTAssertEqual(release.checksumAsset?.name, "LyricBar-0.5.5.zip.sha256")
    }

    func testAnOlderReleaseHasNoChecksum() throws {
        let json = """
        {"tag_name":"v0.4.0","assets":[
          {"name":"LyricBar-0.4.0.zip","size":1,"browser_download_url":"https://example.com/a.zip"}
        ]}
        """
        let release = try JSONDecoder().decode(GitHubRelease.self, from: Data(json.utf8))
        XCTAssertNil(release.zipAsset?.digest)
        XCTAssertNil(release.checksumAsset)
    }
}

final class LyricsImportTests: XCTestCase {
    private func make(_ text: String) -> LRCLIBRecord? {
        LyricsImport.record(fromFile: text, title: "Night Song", artist: "Band", album: "Al", duration: 200)
    }

    func testATimedFileBecomesTimedLyrics() {
        let record = make("\u{FEFF}[ar:Band]\r\n[00:01.00]one\r\n[00:05.00]two\r\n")
        XCTAssertNotNil(record)
        XCTAssertTrue(record?.hasSynced ?? false)
        XCTAssertNil(record?.plainLyrics)
        XCTAssertEqual(LRC.parse(record?.syncedLyrics ?? "").map(\.text), ["one", "two"])
        XCTAssertEqual(record?.duration, 200)
    }

    func testAPlainFileBecomesPlainLyrics() {
        let record = make("first line\nsecond line\n")
        XCTAssertEqual(record?.plainLyrics, "first line\nsecond line")
        XCTAssertFalse(record?.hasSynced ?? true)
    }

    func testAnEmptyFileOrOneWithOnlyTagsGivesNothing() {
        XCTAssertNil(make(""))
        XCTAssertNil(make("  \n\n "))
        XCTAssertNil(make("[ti:Night Song]\n[ar:Band]"))
    }

    func testTheImportedRecordShowsAsLyrics() {
        let record = make("[00:01.00]one\n[00:05.00]two")!
        let lyrics = Lyrics.make(from: record, duration: 200, allowUnsynced: false)
        XCTAssertEqual(lyrics?.lines.count, 2)
    }
}

final class MissCacheTests: XCTestCase {
    private func freshCache() -> (LyricsCache, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lyricbar-miss-\(UUID().uuidString)")
        return (LyricsCache(directory: dir), dir)
    }

    func testAMissIsRememberedForTheWaitAndThenForgotten() {
        let (cache, dir) = freshCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertFalse(cache.isRecentMiss(key: "a", maxAge: 3600))
        cache.saveMiss(key: "a")
        XCTAssertTrue(cache.isRecentMiss(key: "a", maxAge: 3600))
        XCTAssertFalse(cache.isRecentMiss(key: "a", maxAge: 3600, now: Date().addingTimeInterval(3601)))
        XCTAssertFalse(cache.isRecentMiss(key: "b", maxAge: 3600))
    }

    func testRemovingAMissAndClearingTheCacheBothForgetIt() {
        let (cache, dir) = freshCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        cache.saveMiss(key: "a")
        cache.removeMiss(key: "a")
        XCTAssertFalse(cache.isRecentMiss(key: "a", maxAge: 3600))
        cache.saveMiss(key: "b")
        cache.clear()
        XCTAssertFalse(cache.isRecentMiss(key: "b", maxAge: 3600))
    }

    func testAMissIsNotMistakenForALyricsRecord() {
        let (cache, dir) = freshCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        cache.saveMiss(key: "a")
        XCTAssertNil(cache.load(key: "a"))
        XCTAssertNil(cache.load(key: "miss-a"))
        XCTAssertEqual(cache.removeUnsynced(), 0)
    }
}

final class NetEaseTests: XCTestCase {
    private let query = TrackQuery(title: "海闊天空", artist: "Beyond", album: "", duration: 323)

    private let searchJSON = """
    {"code":200,"result":{"songCount":3,"songs":[
      {"id":11,"name":"海阔天空","artists":[{"name":"Beyond"}],"duration":323000},
      {"id":12,"name":"海阔天空 (Live)","artists":[{"name":"Beyond"}],"duration":410000},
      {"id":13,"name":"海阔天空","artists":[{"name":"Someone Else"}],"duration":323000},
      {"id":14,"name":"海阔天空","artists":[{"name":"Beyond"}],"duration":0}
    ]}}
    """

    private let lyricJSON = """
    {"code":200,"lrc":{"lyric":"[00:00.00] 作词 : 黄家驹\\n[00:01.00] 作曲 : 黄家驹\\n[00:20.00]今天我\\n[00:25.00]寒夜里\\n[00:30.00]看雪飘过"}}
    """

    func testReadsSearchResultsAndSkipsOnesWithoutALength() {
        let found = NetEaseSource.parseSearch(Data(searchJSON.utf8))
        XCTAssertEqual(found.map(\.id), [11, 12, 13])
        XCTAssertEqual(found.first?.seconds ?? 0, 323, accuracy: 0.001)
    }

    func testPicksOnlyTheSameSongByTheSameArtistAtTheSameLength() {
        let found = NetEaseSource.parseSearch(Data(searchJSON.utf8))
        // 11 matches in either Chinese script; 12 is a live cut of a different length; 13 is another artist.
        XCTAssertEqual(NetEaseSource.pick(found, for: query).map(\.id), [11])
    }

    func testTurnsDownASongWhoseLengthIsTooFarOff() {
        let far = TrackQuery(title: "海闊天空", artist: "Beyond", album: "", duration: 340)
        XCTAssertTrue(NetEaseSource.pick(NetEaseSource.parseSearch(Data(searchJSON.utf8)), for: far).isEmpty)
    }

    func testDropsCreditLinesAtTheTopOfTheLyrics() {
        let lrc = NetEaseSource.parseLyric(Data(lyricJSON.utf8))
        XCTAssertEqual(LRC.parse(lrc ?? "").map(\.text), ["今天我", "寒夜里", "看雪飘过"])
    }

    func testAnInstrumentalOrEmptyAnswerGivesNothing() {
        XCTAssertNil(NetEaseSource.parseLyric(Data(#"{"code":200,"lrc":{"lyric":"[00:00.00]纯音乐，请欣赏"}}"#.utf8)))
        XCTAssertNil(NetEaseSource.parseLyric(Data(#"{"code":200,"nolyric":true}"#.utf8)))
        XCTAssertNil(NetEaseSource.parseLyric(Data("not json".utf8)))
    }

    func testFindsTimedLyricsThroughTheTwoRequests() async {
        let search = searchJSON, lyric = lyricJSON
        let source = NetEaseSource(fetch: { request in
            Data((request.url?.path.contains("lyric") == true ? lyric : search).utf8)
        })
        let record = await source.find(query)
        XCTAssertEqual(record?.id, -11)
        XCTAssertTrue(record?.hasSynced ?? false)
        XCTAssertNil(record?.duration)
    }

    func testAFailingServiceJustHasNothing() async {
        struct Down: Error {}
        let source = NetEaseSource(fetch: { _ in throw Down() })
        let record = await source.find(query)
        XCTAssertNil(record)
    }

    func testTheSearchRequestCarriesTheTextEncoded() throws {
        let request = NetEaseSource.searchRequest("a&b c+d")
        XCTAssertEqual(request.httpMethod, "POST")
        let body = String(data: try XCTUnwrap(request.httpBody), encoding: .utf8) ?? ""
        var parts = URLComponents()
        parts.percentEncodedQuery = body
        let sent = parts.queryItems?.first { $0.name == "s" }?.value
        XCTAssertEqual(sent, "a&b c+d", body)
    }
}

private struct StubFallback: FallbackLyricsSource {
    let name = "Stub"
    var record: LRCLIBRecord?
    func find(_ query: TrackQuery) async -> LRCLIBRecord? { record }
}

final class FallbackLookupTests: XCTestCase {
    private let query = TrackQuery(title: "Night Song", artist: "Band", album: "Al", duration: 259)
    private let timed = "[00:01.00]one\n[00:05.00]two"

    func testTheOtherSourceIsOnlyAskedWhenLRCLIBHasNothing() async throws {
        let provider = LyricsProvider(client: StubSource())
        let extra = StubFallback(record: makeRecord(id: -5, synced: timed))
        let result = try await provider.lookup(query, extra: extra)
        XCTAssertEqual(result.record?.id, -5)
        XCTAssertNil(result.failure)
        XCTAssertTrue(result.trace.contains { $0.contains("Stub: found") })
    }

    func testLRCLIBsTimedLyricsWinWithoutAskingTheOtherSource() async throws {
        let ours = makeRecord(id: 1, synced: timed)
        let provider = LyricsProvider(client: StubSource(getResult: .success(ours)))
        let extra = StubFallback(record: makeRecord(id: -5, synced: timed))
        let result = try await provider.lookup(query, extra: extra)
        XCTAssertEqual(result.record?.id, 1)
        XCTAssertFalse(result.trace.contains { $0.contains("Stub") })
    }

    func testWithNoOtherSourceNothingChanges() async throws {
        let provider = LyricsProvider(client: StubSource())
        let result = try await provider.lookup(query)
        XCTAssertNil(result.record)
        XCTAssertNil(result.failure)
    }

    func testPlainTextFromLRCLIBIsKeptWhenTheOtherSourceHasNothing() async throws {
        let plain = makeRecord(id: 2, plain: "words only")
        let provider = LyricsProvider(client: StubSource(getResult: .success(plain)))
        let result = try await provider.lookup(query, extra: StubFallback(record: nil))
        XCTAssertEqual(result.record?.id, 2)
        XCTAssertTrue(result.trace.contains { $0.contains("Stub: nothing") })
    }
}

final class TopBarDecisionTests: XCTestCase {
    private func decide(
        content: Bool = true, only: Bool = true, hidden: Bool? = nil, top: Bool = false, previous: Bool = false
    ) -> TopBarDecision.Result {
        TopBarDecision.decide(
            hasContent: content, onlyWhenMenuBarHidden: only, menuBarHidden: hidden,
            pointerAtTop: top, previouslyWanted: previous
        )
    }

    func testShowsWhenTheMenuBarIsHiddenAndThereIsSomethingToShow() {
        XCTAssertEqual(decide(hidden: true), .init(wanted: true, visible: true))
    }

    func testStaysOutOfTheWayWhileTheMenuBarShows() {
        XCTAssertEqual(decide(hidden: false), .init(wanted: false, visible: false))
    }

    func testAnUnreadMenuBarCountsAsShowing() {
        XCTAssertEqual(decide(hidden: nil), .init(wanted: false, visible: false))
    }

    func testAlwaysModeShowsWheneverThereIsContent() {
        XCTAssertEqual(decide(only: false, hidden: false), .init(wanted: true, visible: true))
        XCTAssertEqual(decide(content: false, only: false), .init(wanted: false, visible: false))
    }

    func testNothingToShowMeansNothingShown() {
        XCTAssertEqual(decide(content: false, hidden: true), .init(wanted: false, visible: false))
    }

    func testThePointerAtTheTopHidesTheBarButKeepsTheLastAnswer() {
        XCTAssertEqual(decide(hidden: false, top: true, previous: true), .init(wanted: true, visible: false))
        XCTAssertEqual(decide(hidden: true, top: true, previous: false), .init(wanted: false, visible: false))
    }

    func testAnIdleBarLooksAtTheScreenLessOften() {
        XCTAssertLessThan(TopBarDecision.pollInterval(hasContent: true), TopBarDecision.pollInterval(hasContent: false))
    }
}

final class FrozenPositionGuardTests: XCTestCase {
    func testAPositionThatMovesIsNeverFrozen() {
        var guardian = FrozenPositionGuard()
        XCTAssertFalse(guardian.isFrozen(trackID: "a", position: 10.0, at: 100, playing: true, wasPlaying: true))
        XCTAssertFalse(guardian.isFrozen(trackID: "a", position: 11.0, at: 101, playing: true, wasPlaying: true))
        XCTAssertFalse(guardian.isFrozen(trackID: "a", position: 12.0, at: 102, playing: true, wasPlaying: true))
    }

    func testTheSamePositionASecondLaterWhilePlayingIsFrozen() {
        var guardian = FrozenPositionGuard()
        XCTAssertFalse(guardian.isFrozen(trackID: "a", position: 42.5, at: 100, playing: true, wasPlaying: true))
        XCTAssertTrue(guardian.isFrozen(trackID: "a", position: 42.5, at: 101.1, playing: true, wasPlaying: true))
        // Still the same a few seconds on: still frozen, measured from the last read that moved.
        XCTAssertTrue(guardian.isFrozen(trackID: "a", position: 42.5, at: 105, playing: true, wasPlaying: true))
        // And it is believed again as soon as it moves.
        XCTAssertFalse(guardian.isFrozen(trackID: "a", position: 47.9, at: 106, playing: true, wasPlaying: true))
    }

    func testAQuickRepeatIsNotFrozenYet() {
        var guardian = FrozenPositionGuard()
        XCTAssertFalse(guardian.isFrozen(trackID: "a", position: 5, at: 100, playing: true, wasPlaying: true))
        XCTAssertFalse(guardian.isFrozen(trackID: "a", position: 5, at: 100.4, playing: true, wasPlaying: true))
    }

    func testAPausedPlayerAndAResumeAreNotFrozen() {
        var guardian = FrozenPositionGuard()
        XCTAssertFalse(guardian.isFrozen(trackID: "a", position: 30, at: 100, playing: false, wasPlaying: false))
        XCTAssertFalse(guardian.isFrozen(trackID: "a", position: 30, at: 103, playing: false, wasPlaying: false))
        // Pressing play: same position, but it was not playing before.
        XCTAssertFalse(guardian.isFrozen(trackID: "a", position: 30, at: 105, playing: true, wasPlaying: false))
    }

    func testANewSongOrAResetStartsOver() {
        var guardian = FrozenPositionGuard()
        XCTAssertFalse(guardian.isFrozen(trackID: "a", position: 0, at: 100, playing: true, wasPlaying: true))
        XCTAssertFalse(guardian.isFrozen(trackID: "b", position: 0, at: 102, playing: true, wasPlaying: true))
        guardian.reset()
        XCTAssertFalse(guardian.isFrozen(trackID: "b", position: 0, at: 104, playing: true, wasPlaying: true))
    }
}

final class StuckLineTests: XCTestCase {
    private let lines = [
        LyricLine(id: 0, time: 10, text: "a"),
        LyricLine(id: 1, time: 14, text: "b"),
        LyricLine(id: 2, time: 40, text: "c"),
    ]

    func testALineMayStayUpForItsOwnLengthPlusSlack() {
        XCTAssertEqual(LyricSync.stuckAfter(index: 0, in: lines), 14)
        XCTAssertEqual(LyricSync.stuckAfter(index: 1, in: lines), 36)
    }

    func testTheLastLineHasNoEndToGoBy() {
        XCTAssertNil(LyricSync.stuckAfter(index: 2, in: lines))
        XCTAssertNil(LyricSync.stuckAfter(index: 9, in: lines))
    }
}

// MARK: - Full-screen view: palette and line progress

final class ArtworkPaletteTests: XCTestCase {
    private func image(width: Int, height: Int, pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) -> [UInt8] {
        var bytes: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width {
                let p = pixel(x, y)
                bytes += [p.0, p.1, p.2, 255]
            }
        }
        return bytes
    }

    func testSolidRedGivesARedFirstColour() {
        let bytes = image(width: 16, height: 16) { _, _ in (220, 30, 30) }
        let colours = ArtworkPalette.colors(rgba: bytes, width: 16, height: 16, count: 4)
        XCTAssertEqual(colours.count, 4)
        XCTAssertLessThan(ArtworkPalette.hueDistance(colours[0].hue, 0), 0.03)
    }

    func testTwoColourPictureKeepsBothHues() {
        let bytes = image(width: 20, height: 20) { x, _ in x < 10 ? (30, 60, 230) : (240, 220, 30) }
        let colours = ArtworkPalette.colors(rgba: bytes, width: 20, height: 20, count: 2)
        XCTAssertEqual(colours.count, 2)
        let hues = colours.map(\.hue)
        XCTAssertTrue(hues.contains { ArtworkPalette.hueDistance($0, 0.65) < 0.05 }, "blue missing: \(hues)")
        XCTAssertTrue(hues.contains { ArtworkPalette.hueDistance($0, 0.15) < 0.05 }, "yellow missing: \(hues)")
    }

    func testGreyPictureGetsAQuietPalette() {
        let bytes = image(width: 8, height: 8) { _, _ in (128, 128, 128) }
        let colours = ArtworkPalette.colors(rgba: bytes, width: 8, height: 8, count: 3)
        XCTAssertEqual(colours.count, 3)
        XCTAssertTrue(colours.allSatisfy { $0.saturation < 0.3 })
    }

    func testShortOrEmptyInputFallsBackInsteadOfCrashing() {
        XCTAssertEqual(ArtworkPalette.colors(rgba: [], width: 0, height: 0, count: 4).count, 4)
        XCTAssertEqual(ArtworkPalette.colors(rgba: [1, 2, 3], width: 4, height: 4, count: 4).count, 4)
    }

    func testFallbackIsStableAndDiffersBetweenSongs() {
        let a1 = ArtworkPalette.fallback(seed: "spotify:track:aaa")
        let a2 = ArtworkPalette.fallback(seed: "spotify:track:aaa")
        let b = ArtworkPalette.fallback(seed: "spotify:track:bbb")
        XCTAssertEqual(a1, a2)
        XCTAssertNotEqual(a1, b)
        XCTAssertEqual(a1.count, 4)
    }

    func testHSBRoundTrip() {
        let c = PaletteColor(hue: 0.3, saturation: 0.7, brightness: 0.8)
        XCTAssertEqual(c.hue, 0.3, accuracy: 0.001)
        XCTAssertEqual(c.saturation, 0.7, accuracy: 0.001)
        XCTAssertEqual(c.brightness, 0.8, accuracy: 0.001)
        XCTAssertEqual(PaletteColor(hue: 1.3, saturation: 0.7, brightness: 0.8).hue, 0.3, accuracy: 0.001)
    }

    func testMixedBlendsLinearly() {
        let mid = PaletteColor(red: 0, green: 0, blue: 0).mixed(with: PaletteColor(red: 1, green: 0.5, blue: 0), amount: 0.5)
        XCTAssertEqual(mid.red, 0.5, accuracy: 0.0001)
        XCTAssertEqual(mid.green, 0.25, accuracy: 0.0001)
    }
}

final class LineProgressTests: XCTestCase {
    private let lines = [
        LyricLine(id: 0, time: 10, text: "Hello darkness my old friend"),
        LyricLine(id: 1, time: 20, text: "I've come to talk with you again"),
    ]

    func testTokensKeepTheirSpacesAndSplitWideCharacters() {
        XCTAssertEqual(LineProgress.tokens("a b  c"), ["a ", "b ", "c"])
        XCTAssertEqual(LineProgress.tokens("我愛你 you"), ["我", "愛", "你 ", "you"])
        XCTAssertEqual(LineProgress.tokens("  "), [])
        XCTAssertEqual(LineProgress.tokens(""), [])
    }

    func testLitCountFollowsTheFraction() {
        let t = ["a ", "b ", "c"]
        XCTAssertEqual(LineProgress.litCount(tokens: t, fraction: 0), 0)
        XCTAssertEqual(LineProgress.litCount(tokens: t, fraction: 0.01), 1)
        XCTAssertEqual(LineProgress.litCount(tokens: t, fraction: 0.5), 2)
        XCTAssertEqual(LineProgress.litCount(tokens: t, fraction: 1), 3)
        XCTAssertEqual(LineProgress.litCount(tokens: [], fraction: 0.5), 0)
    }

    func testFractionStartsAtZeroAndEndsBeforeTheNextLine() {
        XCTAssertEqual(LineProgress.fraction(index: 0, in: lines, at: 10), 0, accuracy: 0.0001)
        XCTAssertEqual(LineProgress.fraction(index: 0, in: lines, at: 9), 0, accuracy: 0.0001)
        XCTAssertEqual(LineProgress.fraction(index: 0, in: lines, at: 19.5), 1, accuracy: 0.0001)
        let mid = LineProgress.fraction(index: 0, in: lines, at: 11.5)
        XCTAssertGreaterThan(mid, 0.1)
        XCTAssertLessThan(mid, 0.9)
    }

    func testALongGapDoesNotStretchAShortLine() {
        // 28 letters take about three seconds, not the whole ten-second gap.
        XCTAssertEqual(LineProgress.fraction(index: 0, in: lines, at: 14.5), 1, accuracy: 0.0001)
    }

    func testBadIndexIsZero() {
        XCTAssertEqual(LineProgress.fraction(index: 5, in: lines, at: 12), 0)
        XCTAssertEqual(LineProgress.fraction(index: -1, in: lines, at: 12), 0)
    }
}

final class LyricTranslationTests: XCTestCase {
    func testOnlyLinesWithWordsAreSent() {
        let lines = ["Hello there", "", "♪", "  ...  ", "你好", "99 red balloons"]
        let picked = LyricTranslation.translatable(lines)
        XCTAssertEqual(picked.map(\.index), [0, 4, 5])
        XCTAssertEqual(picked.map(\.text), ["Hello there", "你好", "99 red balloons"])
    }

    func testSameLanguageIgnoresRegionButNotChineseScript() {
        XCTAssertTrue(LyricTranslation.isSameLanguage("en", "en-US"))
        XCTAssertTrue(LyricTranslation.isSameLanguage("pt", "pt_BR"))
        XCTAssertFalse(LyricTranslation.isSameLanguage("ja", "ko"))
        XCTAssertFalse(LyricTranslation.isSameLanguage("zh-Hans", "zh-Hant"))
        XCTAssertTrue(LyricTranslation.isSameLanguage("zh-Hant", "zh-TW"))
        XCTAssertTrue(LyricTranslation.isSameLanguage("zh", "zh-Hans"))
    }

    func testDefaultTargetFollowsTheInterface() {
        XCTAssertEqual(LyricTranslation.defaultTarget(for: .english), "en-US")
        XCTAssertEqual(LyricTranslation.defaultTarget(for: .traditionalChinese), "zh-Hant")
        XCTAssertEqual(LyricTranslation.defaultTarget(for: .simplifiedChinese), "zh-Hans")
    }

    func testDetectionSampleIsCapped() {
        let lines = Array(repeating: String(repeating: "a", count: 100), count: 40)
        XCTAssertEqual(LyricTranslation.detectionSample(lines, limit: 250).count, 250)
        XCTAssertEqual(LyricTranslation.detectionSample(["one", "two"]), "one\ntwo")
    }

    func testCacheKeyChangesWithTextAndTarget() {
        let a = LyricTranslation.cacheKey(texts: ["x", "y"], target: "ja")
        XCTAssertEqual(a, LyricTranslation.cacheKey(texts: ["x", "y"], target: "ja"))
        XCTAssertNotEqual(a, LyricTranslation.cacheKey(texts: ["x", "y"], target: "ko"))
        XCTAssertNotEqual(a, LyricTranslation.cacheKey(texts: ["xy", ""], target: "ja"))
    }

    func testEveryTargetIsListedOnce() {
        let codes = LyricTranslation.targets.map(\.code)
        XCTAssertEqual(Set(codes).count, codes.count)
    }
}

final class JapaneseKoreanTests: XCTestCase {
    func testSystemLanguageFollowsJapaneseAndKorean() {
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["ja-JP", "en-US"]), .japanese)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["ko-KR"]), .korean)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["fr-FR", "ja"]), .japanese)
        XCTAssertEqual(UILanguage.resolve(.system, preferred: ["fr-FR"]), .english)
    }

    override class func setUp() { Translator.source = { InterfaceText.ofTheApp } }

    func testPlaceholdersSurviveTranslation() {
        func placeholders(_ text: String) -> [String] {
            let pattern = try! NSRegularExpression(pattern: "%[-+0-9.]*[@dfs]")
            let range = NSRange(text.startIndex..., in: text)
            return pattern.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
        }
        for (english, japanese) in InterfaceText(InterfaceText.ofTheApp).japanese {
            XCTAssertEqual(placeholders(english), placeholders(japanese), english)
        }
        for (english, korean) in InterfaceText(InterfaceText.ofTheApp).korean {
            XCTAssertEqual(placeholders(english), placeholders(korean), english)
        }
    }

    func testTranslatorUsesThem() {
        let translator = Translator()
        translator.setLanguage(.japanese)
        XCTAssertEqual(translator.tr("Settings…"), "設定…")
        translator.setLanguage(.korean)
        XCTAssertEqual(translator.tr("Settings…"), "설정…")
        XCTAssertEqual(translator.tr("a string that has no translation"), "a string that has no translation")
    }

    func testTranslationTargetFollowsThem() {
        XCTAssertEqual(LyricTranslation.defaultTarget(for: .japanese), "ja")
        XCTAssertEqual(LyricTranslation.defaultTarget(for: .korean), "ko")
    }
}

final class LRCLIBPublishTests: XCTestCase {
    private let lines = [
        LyricLine(id: 0, time: 12.34, text: "Hello"),
        LyricLine(id: 1, time: 61.5, text: "World"),
    ]

    private func record(id: Int = 7, duration: Double? = 200.4) -> LRCLIBRecord {
        LRCLIBRecord(id: id, trackName: "Song", artistName: "Band", albumName: "Album", duration: duration, plainLyrics: nil, syncedLyrics: "[00:10.00] Hello")
    }

    func testSyncedTextMovesEveryLine() {
        XCTAssertEqual(LRCLIBPublish.syncedText(lines: lines, shift: 1), "[00:13.34] Hello\n[01:02.50] World")
        XCTAssertEqual(LRCLIBPublish.syncedText(lines: lines, shift: -20), "[00:00.00] Hello\n[00:41.50] World")
    }

    func testPayloadCarriesTheSongAndShiftedLyrics() throws {
        let payload = try XCTUnwrap(LRCLIBPublish.payload(record: record(), lines: lines, shift: 0.8))
        XCTAssertEqual(payload.trackName, "Song")
        XCTAssertEqual(payload.artistName, "Band")
        XCTAssertEqual(payload.albumName, "Album")
        XCTAssertEqual(payload.duration, 200)
        XCTAssertEqual(payload.plainLyrics, "Hello\nWorld")
        XCTAssertTrue(payload.syncedLyrics.hasPrefix("[00:13.14] Hello"))
    }

    func testPayloadRefusesWhatShouldNotBeShared() {
        XCTAssertNil(LRCLIBPublish.payload(record: record(id: -5), lines: lines, shift: 1), "NetEase and imported lyrics are not LRCLIB's")
        XCTAssertNil(LRCLIBPublish.payload(record: record(id: -1), lines: lines, shift: 1))
        XCTAssertNil(LRCLIBPublish.payload(record: record(duration: nil), lines: lines, shift: 1))
        XCTAssertNil(LRCLIBPublish.payload(record: record(), lines: [], shift: 1))
        XCTAssertNil(LRCLIBPublish.payload(record: record(), lines: lines, shift: 0.1), "too small to be a correction")
        XCTAssertNil(LRCLIBPublish.payload(record: record(), lines: lines, shift: 45), "too large to trust")
        XCTAssertNil(LRCLIBPublish.payload(record: record(), lines: lines, shift: .nan))
    }

    func testHexDecoding() {
        XCTAssertEqual(LRCLIBPublish.bytes(fromHex: "00ff10"), [0, 255, 16])
        XCTAssertEqual(LRCLIBPublish.bytes(fromHex: "ABcd"), [0xab, 0xcd])
        XCTAssertNil(LRCLIBPublish.bytes(fromHex: "abc"))
        XCTAssertNil(LRCLIBPublish.bytes(fromHex: "zz"))
    }

    func testProofOfWorkFindsAndChecksANonce() async throws {
        // A target whose first byte is 0x20 is beaten by about one hash in eight.
        let target = "20" + String(repeating: "ff", count: 31)
        let found = await LRCLIBPublish.solve(prefix: "abc123", targetHex: target, workers: 3)
        let nonce = try XCTUnwrap(found)
        let number = try XCTUnwrap(UInt64(nonce))
        XCTAssertTrue(LRCLIBPublish.isValid(prefix: "abc123", nonce: number, target: try XCTUnwrap(LRCLIBPublish.bytes(fromHex: target))))
        let impossible = String(repeating: "00", count: 32)
        let none = await LRCLIBPublish.solve(prefix: "abc123", targetHex: impossible, workers: 2, limit: 5_000)
        XCTAssertNil(none)
        let broken = await LRCLIBPublish.solve(prefix: "abc123", targetHex: "xyz")
        XCTAssertNil(broken)
    }

    func testTheCheckIsStrictlyBelowTheTarget() {
        // SHA-256 of "a0" is not all zeros, so nothing is below an all-zero target.
        XCTAssertFalse(LRCLIBPublish.isValid(prefix: "a", nonce: 0, target: [UInt8](repeating: 0, count: 32)))
        XCTAssertTrue(LRCLIBPublish.isValid(prefix: "a", nonce: 0, target: [UInt8](repeating: 255, count: 32)))
    }
}

// MARK: - Word timing

final class WordTimingTests: XCTestCase {
    func testEnhancedLineKeepsItsWordsAndTheSameText() {
        let line = LRC.parse("[00:10.00]<00:10.00>Hello <00:10.50>big <00:11.25>world").first
        XCTAssertEqual(line?.text, "Hello big world")
        XCTAssertEqual(line?.words.map(\.text), ["Hello ", "big ", "world"])
        assertTimes(line?.words.map(\.time) ?? [], [10.0, 10.5, 11.25])
    }

    func testTextBeforeTheFirstTagStartsAtTheLineTime() {
        let line = LRC.parse("[00:20.00]Oh <00:20.40>yeah").first
        XCTAssertEqual(line?.text, "Oh yeah")
        XCTAssertEqual(line?.words.first?.time ?? -1, 20.0, accuracy: 0.001)
        XCTAssertEqual(line?.words.count, 2)
    }

    func testPlainLinesHaveNoWords() {
        XCTAssertEqual(LRC.parse("[00:05.00]Just a line").first?.words.count, 0)
    }

    func testWordsGoingBackwardsAreDroppedButTheTextStays() {
        let line = LRC.parse("[00:10.00]<00:10.50>one <00:10.00>two").first
        XCTAssertEqual(line?.text, "one two")
        XCTAssertEqual(line?.words.count, 0)
    }

    func testOneWordIsNotEnoughForWordTiming() {
        let line = LRC.parse("[00:10.00]<00:10.20>solo").first
        XCTAssertEqual(line?.text, "solo")
        XCTAssertEqual(line?.words.count, 0)
    }

    func testRepeatedLinesDoNotGetWordTimes() {
        // The word times belong to one moment in the song, so a repeat of the line can't use them.
        let lines = LRC.parse("[00:10.00][00:30.00]<00:10.00>la <00:10.50>la")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.allSatisfy { $0.words.isEmpty })
        XCTAssertTrue(lines.allSatisfy { $0.text == "la la" })
    }

    func testProgressFollowsTheWordsNotTheEvenPace() {
        let words = [
            LyricWord(time: 10, text: "aaaa "),
            LyricWord(time: 14, text: "bbbb "),
            LyricWord(time: 15, text: "cccc"),
        ]
        let line = LyricLine(id: 0, time: 10, text: "aaaa bbbb cccc", words: words)
        let tokens = LineProgress.tokens(line.text)
        func lit(at t: TimeInterval) -> Int {
            LineProgress.litCount(tokens: tokens, fraction: LineProgress.fraction(index: 0, in: [line], at: t))
        }
        XCTAssertEqual(lit(at: 9.9), 0)
        XCTAssertEqual(lit(at: 10.0), 1)
        XCTAssertEqual(lit(at: 13.9), 1, "the second word is not lit before its time")
        XCTAssertEqual(lit(at: 14.0), 2)
        XCTAssertEqual(lit(at: 15.0), 3)
    }
}

private func assertTimes(_ a: [Double], _ b: [Double], file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: 0.001, file: file, line: line) }
}

// MARK: - Timing a song by hand

final class TapSyncTests: XCTestCase {
    func testRowsDropBlankLinesAndTagLines() {
        let text = "[ti:Song]\n[ar:Someone]\n\nFirst line\n  \nSecond line  \n"
        XCTAssertEqual(TapSync.rows(from: text), ["First line", "Second line"])
    }

    func testRowsKeepBracketedLyricsThatAreNotTags() {
        XCTAssertEqual(TapSync.rows(from: "[Chorus]\nla la"), ["[Chorus]", "la la"])
    }

    func testTapsBecomeLrcWithTheReactionTakenOff() throws {
        let lrc = try XCTUnwrap(TapSync.lrc(rows: ["a", "b"], taps: [1.18, 5.68], reaction: 0.18))
        XCTAssertEqual(lrc, "[00:01.00] a\n[00:05.50] b")
        let parsed = LRC.parse(lrc)
        XCTAssertEqual(parsed.map(\.text), ["a", "b"])
    }

    func testAnEarlyTapIsHeldAtTheLineBefore() throws {
        let lrc = try XCTUnwrap(TapSync.lrc(rows: ["a", "b"], taps: [10, 9], reaction: 0))
        XCTAssertEqual(LRC.parse(lrc).map(\.time), [10, 10])
    }

    func testATapBeforeTheReactionTimeStartsAtZero() throws {
        let lrc = try XCTUnwrap(TapSync.lrc(rows: ["a"], taps: [0.05], reaction: 0.18))
        XCTAssertEqual(lrc, "[00:00.00] a")
    }

    func testMissingOrBadTapsGiveNothing() {
        XCTAssertNil(TapSync.lrc(rows: ["a", "b"], taps: [1]))
        XCTAssertNil(TapSync.lrc(rows: [], taps: []))
        XCTAssertNil(TapSync.lrc(rows: ["a"], taps: [.nan]))
        XCTAssertNil(TapSync.lrc(rows: ["a"], taps: [-1]))
    }
}

// MARK: - A lyric window the system is not drawing

final class DrawRecoveryTests: XCTestCase {
    func testNothingToDoWhileDrawn() {
        XCTAssertEqual(DrawRecovery.action(failures: 0, canStepDockAside: true), .nothing)
        XCTAssertEqual(DrawRecovery.action(failures: 0, canStepDockAside: false), .nothing)
    }

    func testFirstMissOrdersTheWindowInAgain() {
        XCTAssertEqual(DrawRecovery.action(failures: 1, canStepDockAside: true), .orderAgain)
    }

    func testSecondMissStepsTheDockIconAsideWhenThereIsOne() {
        XCTAssertEqual(DrawRecovery.action(failures: 2, canStepDockAside: true), .dockIconAside)
        XCTAssertEqual(DrawRecovery.action(failures: 2, canStepDockAside: false), .registerAgain)
    }

    func testItKeepsTryingWithoutGivingUp() {
        for failures in 3...30 {
            let action = DrawRecovery.action(failures: failures, canStepDockAside: false)
            XCTAssertEqual(action, failures % 3 == 0 ? .registerAgain : .orderAgain, "failure \(failures)")
        }
    }

    func testLogsTheFirstMissesThenOnlyNowAndThen() {
        XCTAssertTrue(DrawRecovery.worthLogging(failures: 1))
        XCTAssertTrue(DrawRecovery.worthLogging(failures: 4))
        XCTAssertFalse(DrawRecovery.worthLogging(failures: 5))
        XCTAssertFalse(DrawRecovery.worthLogging(failures: 19))
        XCTAssertTrue(DrawRecovery.worthLogging(failures: 20))
    }
}

// MARK: - lyricbar:// links

final class LyricBarURLTests: XCTestCase {
    private func parse(_ text: String) -> LyricBarURL.Command? { URL(string: text).flatMap(LyricBarURL.parse) }

    func testSwitchesToggleByDefaultAndTakeOnOrOff() {
        XCTAssertEqual(parse("lyricbar://fullscreen"), .fullScreen(.toggle))
        XCTAssertEqual(parse("lyricbar://fullscreen/on"), .fullScreen(.on))
        XCTAssertEqual(parse("lyricbar://fullscreen/off"), .fullScreen(.off))
        XCTAssertEqual(parse("lyricbar://lyrics/on"), .floatingLyrics(.on))
        XCTAssertEqual(parse("lyricbar://topbar/off"), .topBar(.off))
        XCTAssertEqual(parse("lyricbar://topbar/toggle"), .topBar(.toggle))
        XCTAssertEqual(parse("lyricbar://power"), .power(.toggle))
        XCTAssertEqual(parse("lyricbar://power/off"), .power(.off))
        XCTAssertEqual(parse("lyricbar://power/on"), .power(.on))
    }

    func testHostAndSwitchAreNotCaseSensitive() {
        XCTAssertEqual(parse("LyricBar://FullScreen/ON"), .fullScreen(.on))
    }

    func testPlainCommands() {
        XCTAssertEqual(parse("lyricbar://reload"), .reload)
        XCTAssertEqual(parse("lyricbar://settings"), .settings)
    }

    func testOffsetIsRoundedAndLimited() {
        XCTAssertEqual(parse("lyricbar://offset?by=0.5"), .offset(0.5))
        XCTAssertEqual(parse("lyricbar://offset?by=-1.26"), .offset(-1.3))
        XCTAssertEqual(parse("lyricbar://offset?by=5"), .offset(5))
        XCTAssertNil(parse("lyricbar://offset?by=5.1"))
        XCTAssertNil(parse("lyricbar://offset?by=-9"))
        XCTAssertNil(parse("lyricbar://offset?by=soon"))
        XCTAssertNil(parse("lyricbar://offset"))
        XCTAssertNil(parse("lyricbar://offset?by=nan"))
    }

    func testUnknownThingsAreTurnedDown() {
        XCTAssertNil(parse("lyricbar://explode"))
        XCTAssertNil(parse("lyricbar://fullscreen/maybe"))
        XCTAssertNil(parse("https://example.com/fullscreen"))
        XCTAssertNil(parse("lyricbar:///fullscreen"))
    }
}

// MARK: - Settings file

final class SettingsBackupTests: XCTestCase {
    private let prefs = Data(#"{"clickToSeek":true,"hideInApps":["us.zoom.xos"],"fontSize":28.5}"#.utf8)

    func testRoundTripKeepsEverything() throws {
        let file = try XCTUnwrap(SettingsBackup.wrap(preferencesJSON: prefs, appVersion: "0.7.0", now: Date(timeIntervalSince1970: 0)))
        let back = try XCTUnwrap(SettingsBackup.unwrap(file))
        let a = try JSONSerialization.jsonObject(with: prefs) as? NSDictionary
        let b = try JSONSerialization.jsonObject(with: back) as? NSDictionary
        XCTAssertEqual(a, b)
        let text = String(decoding: file, as: UTF8.self)
        XCTAssertTrue(text.contains("LyricBar settings"))
        XCTAssertTrue(text.contains("0.7.0"))
        XCTAssertTrue(text.contains("1970-01-01"))
    }

    func testWrapRefusesDataThatIsNotAnObject() {
        XCTAssertNil(SettingsBackup.wrap(preferencesJSON: Data("[1,2]".utf8), appVersion: "0.7.0"))
        XCTAssertNil(SettingsBackup.wrap(preferencesJSON: Data("nope".utf8), appVersion: "0.7.0"))
    }

    func testOtherFilesAreTurnedDown() {
        XCTAssertNil(SettingsBackup.unwrap(Data(#"{"format":"Something else","version":1,"preferences":{}}"#.utf8)))
        XCTAssertNil(SettingsBackup.unwrap(Data(#"{"version":1,"preferences":{}}"#.utf8)))
        XCTAssertNil(SettingsBackup.unwrap(Data(#"{"format":"LyricBar settings","version":1}"#.utf8)))
        XCTAssertNil(SettingsBackup.unwrap(Data("not json".utf8)))
    }

    func testANewerFormatIsTurnedDown() {
        XCTAssertNil(SettingsBackup.unwrap(Data(#"{"format":"LyricBar settings","version":99,"preferences":{}}"#.utf8)))
        XCTAssertNil(SettingsBackup.unwrap(Data(#"{"format":"LyricBar settings","version":0,"preferences":{}}"#.utf8)))
    }

    func testAHugeFileIsTurnedDownBeforeItIsRead() {
        let big = Data(repeating: 0x20, count: SettingsBackup.maxBytes + 1)
        XCTAssertNil(SettingsBackup.unwrap(big))
    }
}

// MARK: - Apple Music equalizer

final class MusicEQTests: XCTestCase {
    func testEveryModeHasTenBandsInRange() {
        XCTAssertFalse(MusicEQ.modes.isEmpty)
        for mode in MusicEQ.modes {
            XCTAssertEqual(mode.bands.count, MusicEQ.bandCount, mode.id)
            XCTAssertTrue(mode.bands.allSatisfy { abs($0) <= MusicEQ.maxGain }, mode.id)
        }
        XCTAssertEqual(MusicEQ.mode(id: "opera")?.title, "Opera")
        XCTAssertNil(MusicEQ.mode(id: "nope"))
        XCTAssertEqual(Set(MusicEQ.modes.map(\.id)).count, MusicEQ.modes.count)
    }

    func testClampedPadsTrimsAndSteadiesTheGains() {
        XCTAssertEqual(MusicEQ.clamped([]), Array(repeating: 0, count: 10))
        XCTAssertEqual(MusicEQ.clamped([20, -20, 1.26, .nan, .infinity]).prefix(5).map { $0 }, [12, -12, 1.5, 0, 0])
        XCTAssertEqual(MusicEQ.clamped(Array(repeating: 1, count: 15)).count, 10)
    }

    func testPreampLowersBoostsOnly() {
        XCTAssertEqual(MusicEQ.autoPreamp(for: Array(repeating: 0, count: 10)), 0)
        XCTAssertEqual(MusicEQ.autoPreamp(for: [-6, -6, 0, 0, 0, 0, 0, 0, 0, 0]), 0)
        XCTAssertEqual(MusicEQ.autoPreamp(for: [6, 0, 0, 0, 0, 0, 0, 0, 0, 0]), -3)
        XCTAssertEqual(MusicEQ.autoPreamp(for: [12, 0, 0, 0, 0, 0, 0, 0, 0, 0]), -6)
    }

    func testScriptSetsAllTenBandsAndSwitchesTheEqualizerOn() {
        let script = MusicEQ.applyScript(bands: [6, 5, 4, 2, 0, 0, 0, 0, 0, -1.5])
        for index in 1...10 { XCTAssertTrue(script.contains("set band \(index) of lbPreset to"), "band \(index)") }
        XCTAssertTrue(script.contains("set band 1 of lbPreset to 6.0"))
        XCTAssertTrue(script.contains("set band 10 of lbPreset to -1.5"))
        XCTAssertTrue(script.contains("set preamp of lbPreset to -3.0"))
        XCTAssertTrue(script.contains("set EQ enabled to true"))
        XCTAssertTrue(script.contains("set current EQ preset to lbPreset"))
        XCTAssertTrue(script.contains("\"LyricBar\""))
    }

    func testScriptNumbersUseDotsAndNeverNegativeZero() {
        let script = MusicEQ.applyScript(bands: [-0.0, 0.2, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertFalse(script.contains("-0.0"))
        XCTAssertFalse(script.contains(","))
    }

    func testTurningItOff() {
        XCTAssertTrue(MusicEQ.disableScript.contains("set EQ enabled to false"))
    }
}

// MARK: - Hiding in some apps, idle full screen, menu bar line

final class AppRulesTests: XCTestCase {
    func testHidesOnlyForChosenApps() {
        let chosen = ["us.zoom.xos", "com.apple.Keynote"]
        XCTAssertTrue(FrontAppRule.hides(frontBundleID: "us.zoom.xos", chosen: chosen, ownBundleID: "me.lyricbar"))
        XCTAssertFalse(FrontAppRule.hides(frontBundleID: "com.apple.Safari", chosen: chosen, ownBundleID: "me.lyricbar"))
        XCTAssertFalse(FrontAppRule.hides(frontBundleID: nil, chosen: chosen, ownBundleID: nil))
        XCTAssertFalse(FrontAppRule.hides(frontBundleID: "", chosen: [""], ownBundleID: nil))
    }

    func testLyricBarItselfNeverHidesTheLyrics() {
        XCTAssertFalse(FrontAppRule.hides(frontBundleID: "me.lyricbar", chosen: ["me.lyricbar"], ownBundleID: "me.lyricbar"))
    }

    func testAddingKeepsTheListTidy() {
        XCTAssertEqual(FrontAppRule.adding("a", to: []), ["a"])
        XCTAssertEqual(FrontAppRule.adding("a", to: ["a"]), ["a"])
        XCTAssertEqual(FrontAppRule.adding("  ", to: ["a"]), ["a"])
        XCTAssertEqual(FrontAppRule.adding(" b ", to: ["a"]), ["a", "b"])
        XCTAssertEqual(FrontAppRule.adding("c", to: ["a", "b"], limit: 2), ["a", "b"])
    }

    private func idle(_ seconds: Double, enabled: Bool = true, playing: Bool = true, showing: Bool = false,
                      byIdle: Bool = false, armed: Bool = true) -> IdleFullScreen.Action {
        IdleFullScreen.action(enabled: enabled, idle: seconds, threshold: 300, playing: playing,
                              fullScreenShowing: showing, openedByIdle: byIdle, armed: armed)
    }

    func testOpensOnceTheMacHasBeenLeftAloneWhileMusicPlays() {
        XCTAssertEqual(idle(299), .nothing)
        XCTAssertEqual(idle(300), .open)
        XCTAssertEqual(idle(900), .open)
    }

    func testTheAwayViewClosesOnWhicheverInputTheSettingCountsAsComingBack() {
        // The pointer moved a moment ago, but no key, click or scroll for a long while.
        func closes(touch: Double) -> IdleFullScreen.Action {
            IdleFullScreen.action(enabled: true, idle: 0.2, threshold: 300, playing: true,
                                  fullScreenShowing: true, openedByIdle: true, armed: false, touchIdle: touch)
        }
        XCTAssertEqual(closes(touch: 0.2), .close, "any input counted: the movement ends it")
        XCTAssertEqual(closes(touch: 90), .nothing, "only keys and clicks counted: a moved pointer does not")
        XCTAssertEqual(closes(touch: 1.9), .close)
        // A view the person opened themselves is never closed by it.
        XCTAssertEqual(IdleFullScreen.action(enabled: true, idle: 0.1, threshold: 300, playing: true,
                                             fullScreenShowing: true, openedByIdle: false, armed: true, touchIdle: 0.1), .nothing)
    }

    private func lock(_ seconds: Double, enabled: Bool = true, locked: Bool = true, playing: Bool = true,
                      showing: Bool = false, byLock: Bool = false, touched: Bool = false) -> LockScreenLyrics.Action {
        LockScreenLyrics.action(enabled: enabled, locked: locked, playing: playing, showing: showing,
                                shownByLock: byLock, touchedSinceLock: touched, idle: seconds)
    }

    func testLyricsComeUpOnTheLockScreenAfterAFewSecondsOfMusic() {
        XCTAssertEqual(lock(3), .nothing)
        XCTAssertEqual(lock(4), .open)
    }

    func testLyricsStayOffTheLockScreenWhenOffUnlockedSilentOrAlreadyShowing() {
        XCTAssertEqual(lock(30, enabled: false), .nothing)
        XCTAssertEqual(lock(30, locked: false), .nothing)
        XCTAssertEqual(lock(30, playing: false), .nothing)
        XCTAssertEqual(lock(30, showing: true), .nothing)
    }

    func testTouchingTheMacTakesTheLyricsOffTheLockScreenAndTheyWaitLongerToReturn() {
        XCTAssertEqual(lock(0.5, showing: true, byLock: true), .close)
        XCTAssertEqual(lock(5, showing: true, byLock: true), .nothing)
        XCTAssertEqual(lock(10, touched: true), .nothing)
        XCTAssertEqual(lock(20, touched: true), .open)
    }

    func testSigningInClosesWhatTheLockOpenedAndNothingElse() {
        XCTAssertEqual(lock(30, locked: false, showing: true, byLock: true), .close)
        XCTAssertEqual(lock(0.5, locked: true, showing: true, byLock: false), .nothing)
    }

    func testDoesNotOpenWhenOffNotPlayingAlreadyShowingOrNotArmed() {
        XCTAssertEqual(idle(900, enabled: false), .nothing)
        XCTAssertEqual(idle(900, playing: false), .nothing)
        XCTAssertEqual(idle(900, showing: true), .nothing)
        XCTAssertEqual(idle(900, armed: false), .nothing)
    }

    func testClosesWhenThePersonIsBackButOnlyWhatItOpened() {
        XCTAssertEqual(idle(0.5, showing: true, byIdle: true), .close)
        XCTAssertEqual(idle(0.5, showing: true, byIdle: false), .nothing)
        XCTAssertEqual(idle(500, showing: true, byIdle: true), .nothing)
        XCTAssertEqual(idle(0.5, showing: false, byIdle: true), .nothing)
    }

    func testTheMenuBarLineIsShortAndOnOneLine() {
        XCTAssertEqual(MenuBarLyric.shorten("Hello"), "Hello")
        XCTAssertEqual(MenuBarLyric.shorten("one\ntwo"), "one two")
        let long = String(repeating: "word ", count: 20)
        let short = MenuBarLyric.shorten(long, limit: 12)
        XCTAssertTrue(short.hasSuffix("…"))
        XCTAssertLessThanOrEqual(short.count, 12)
        XCTAssertEqual(MenuBarLyric.shorten("   "), "")
        XCTAssertEqual(MenuBarLyric.shorten("一二三四五六七八九十", limit: 5), "一二三四…")
    }
}

final class FollowRuleTests: XCTestCase {
    private func decide(
        enabled: Bool = true, otherRunning: Bool = true, otherState: String? = "Playing",
        currentRunning: Bool = false, currentPlaying: Bool = false, since: TimeInterval = .infinity
    ) -> Bool {
        FollowRule.shouldSwitch(
            enabled: enabled, otherRunning: otherRunning, otherLastState: otherState,
            currentRunning: currentRunning, currentPlaying: currentPlaying, sinceLastSwitch: since
        )
    }

    func testSwitchesWhenOnlyTheOtherAppIsPlaying() {
        XCTAssertTrue(decide())                                            // followed app is closed
        XCTAssertTrue(decide(currentRunning: true, currentPlaying: false)) // open but paused
    }

    func testStaysWhenTheFollowedAppIsPlaying() {
        XCTAssertFalse(decide(currentRunning: true, currentPlaying: true))
    }

    func testIgnoresAnOtherAppThatIsNotPlayingOrNotOpen() {
        XCTAssertFalse(decide(otherState: "Paused"))
        XCTAssertFalse(decide(otherState: "Stopped"))
        XCTAssertFalse(decide(otherState: nil))
        // It announced "Playing" and then quit without saying stopped.
        XCTAssertFalse(decide(otherRunning: false))
    }

    func testRespectsTheSetting() {
        XCTAssertFalse(decide(enabled: false))
    }

    func testDoesNotFlipBackAndForth() {
        XCTAssertFalse(decide(since: 3))
        XCTAssertTrue(decide(since: FollowRule.minimumGap))
    }

    func testOtherIsPlayingForTheMenuHint() {
        XCTAssertTrue(FollowRule.otherIsPlaying(otherRunning: true, otherLastState: "Playing"))
        XCTAssertFalse(FollowRule.otherIsPlaying(otherRunning: true, otherLastState: "Paused"))
        XCTAssertFalse(FollowRule.otherIsPlaying(otherRunning: false, otherLastState: "Playing"))
    }
}

final class LyricsConsensusTests: XCTestCase {
    private let query = TrackQuery(title: "Song", artist: "Artist", album: "", duration: 264)

    /// The path a lookup takes when the exact lookup's copy is the wrong length and a search
    /// then finds one closer in length: that copy is checked against the others as well.
    func testTheCheckAlsoRunsWhenASearchFindsACloserLengthCopy() async throws {
        let wrongLength = record(90, start: 15.5, length: 275)
        let odd = record(1, start: 11.5, length: 264)                 // exact length, timed 4 s early
        let others = (2...7).map { record($0, start: 15.5, length: 264 + Double($0) * 0.9) }
        let source = TimingStubSource(getResult: wrongLength, searchResult: [wrongLength, odd] + others)
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertNotEqual(result.record?.id, 1)
        XCTAssertTrue(result.trace.contains { $0.contains("agree on timing") })
    }

    func testTheCheckRunsOnTheExactLookupPathToo() async throws {
        let odd = record(1, start: 11.5, length: 264)
        let others = (2...7).map { record($0, start: 15.5, length: 264 + Double($0) * 0.9) }
        let source = TimingStubSource(getResult: odd, searchResult: [odd] + others)
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertNotEqual(result.record?.id, 1)
    }

    func testAFailingSearchDuringTheCheckKeepsTheCopyInHand() async throws {
        let odd = record(1, start: 11.5, length: 264)
        let source = TimingStubSource(getResult: odd, searchResult: nil)
        let result = try await LyricsProvider(client: source).lookup(query)
        XCTAssertEqual(result.record?.id, 1)
    }

    /// Ten lines five seconds apart, starting at `start`.
    private func lrc(_ start: Double) -> String {
        (0..<10).map { i in
            let t = start + Double(i) * 5
            return String(format: "[%02d:%05.2f]line number %d", Int(t) / 60, t.truncatingRemainder(dividingBy: 60), i)
        }.joined(separator: "\n")
    }

    private func record(_ id: Int, start: Double, length: Double, title: String = "Song") -> LRCLIBRecord {
        LRCLIBRecord(id: id, trackName: title, artistName: "Artist", albumName: nil, duration: length,
                     instrumental: false, plainLyrics: nil, syncedLyrics: lrc(start))
    }

    func testTheOddOneOutGivesWayToTheMajority() {
        let odd = record(1, start: 11.5, length: 264)       // exact length, but timed 4 s earlier
        let others = [
            record(2, start: 15.5, length: 266), record(3, start: 15.5, length: 262.5),
            record(4, start: 15.5, length: 262), record(5, start: 15.5, length: 264.8),
            record(6, start: 15.5, length: 268), record(7, start: 15.5, length: 261),
        ]
        let pick = LyricsConsensus.pick(preferred: odd, among: others, for: query)
        XCTAssertEqual(pick.record.id, 5)           // the majority's copy closest in length
        XCTAssertNotNil(pick.note)
        XCTAssertTrue(pick.note?.contains("#1") == true)
    }

    func testAPickInTheMajorityStays() {
        let mine = record(1, start: 15.5, length: 264)
        let others = [
            record(2, start: 15.5, length: 266), record(3, start: 15.6, length: 263),
            record(4, start: 15.4, length: 265), record(5, start: 11.5, length: 264),
        ]
        XCTAssertEqual(LyricsConsensus.pick(preferred: mine, among: others, for: query).record.id, 1)
    }

    func testSmallDifferencesAreNotTreatedAsDisagreement() {
        let mine = record(1, start: 15.0, length: 264)
        let others = (2...6).map { record($0, start: 15.5, length: 264 + Double($0)) }
        XCTAssertEqual(LyricsConsensus.pick(preferred: mine, among: others, for: query).record.id, 1)
    }

    func testABigMajorityOutvotesACopyAboutASecondOff() {
        let mine = record(1, start: 14.5, length: 264)          // one second later than the rest
        let others = (2...9).map { record($0, start: 15.5, length: 264 + Double($0) * 0.3) }
        let pick = LyricsConsensus.pick(preferred: mine, among: others, for: query)
        XCTAssertNotEqual(pick.record.id, 1)
        XCTAssertTrue(pick.note?.contains("runs") == true)
    }

    func testASmallMajorityDoesNotMoveACopyAboutASecondOff() {
        let mine = record(1, start: 14.5, length: 264)
        let others = (2...5).map { record($0, start: 15.5, length: 264 + Double($0) * 0.3) }
        let pick = LyricsConsensus.pick(preferred: mine, among: others, for: query)
        XCTAssertEqual(pick.record.id, 1)
        XCTAssertTrue(pick.note?.contains("could not be told apart") == true)
    }

    func testABigMajorityDoesNotMoveACopyLessThanThreeQuartersOfASecondOff() {
        let mine = record(1, start: 15.0, length: 264)
        let others = (2...9).map { record($0, start: 15.5, length: 264 + Double($0) * 0.3) }
        XCTAssertEqual(LyricsConsensus.pick(preferred: mine, among: others, for: query).record.id, 1)
    }

    func testTooFewCopiesToJudge() {
        let odd = record(1, start: 11.5, length: 264)
        let pick = LyricsConsensus.pick(preferred: odd, among: [record(2, start: 15.5, length: 264), record(3, start: 15.5, length: 265)], for: query)
        XCTAssertEqual(pick.record.id, 1)
        XCTAssertNil(pick.note)
    }

    func testNoClearMajorityKeepsTheFirstPick() {
        let odd = record(1, start: 11.5, length: 264)
        let others = [
            record(2, start: 15.5, length: 264), record(3, start: 15.5, length: 264),
            record(4, start: 19.5, length: 264), record(5, start: 19.5, length: 264),
        ]
        XCTAssertEqual(LyricsConsensus.pick(preferred: odd, among: others, for: query).record.id, 1)
    }

    func testCopiesOfOtherSongsOrLengthsAreIgnored() {
        let odd = record(1, start: 11.5, length: 264)
        var others = (2...6).map { record($0, start: 15.5, length: 264, title: "Another Song") }
        others += (7...12).map { record($0, start: 15.5, length: 400) }    // a live or extended cut
        XCTAssertEqual(LyricsConsensus.pick(preferred: odd, among: others, for: query).record.id, 1)
    }

    func testTraditionalAndSimplifiedTitlesCountAsTheSameSong() {
        let q = TrackQuery(title: "小幸運", artist: "Artist", album: "", duration: 264)
        let odd = record(1, start: 11.5, length: 264, title: "小幸運")
        let others = (2...7).map { record($0, start: 15.5, length: 264, title: "小幸运") }
        XCTAssertNotEqual(LyricsConsensus.pick(preferred: odd, among: others, for: q).record.id, 1)
    }
}

private struct TimingStubSource: LyricsSource {
    struct Down: Error {}
    var getResult: LRCLIBRecord?
    var searchResult: [LRCLIBRecord]?
    func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { getResult }
    func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] {
        guard let searchResult else { throw Down() }
        return searchResult
    }
}

final class FullScreenProgressTests: XCTestCase {
    func testEachWordHasItsOwnProgress() {
        let tokens = LineProgress.tokens("one two three")
        XCTAssertEqual(LineProgress.tokenProgress(tokens: tokens, fraction: 0), [0, 0, 0])
        XCTAssertEqual(LineProgress.tokenProgress(tokens: tokens, fraction: 1), [1, 1, 1])
        let half = LineProgress.tokenProgress(tokens: tokens, fraction: 0.5)
        XCTAssertEqual(half.count, 3)
        XCTAssertEqual(half[0], 1, accuracy: 0.0001)
        XCTAssertGreaterThan(half[1], 0)
        XCTAssertLessThan(half[1], 1)
        XCTAssertEqual(half[2], 0, accuracy: 0.0001)
        XCTAssertEqual(LineProgress.tokenProgress(tokens: [], fraction: 0.5), [])
    }

    func testProgressNeverGoesBackwardsAlongTheLine() {
        let tokens = LineProgress.tokens("天天天天天天")
        var last = -1.0
        for step in 0...20 {
            let p = LineProgress.tokenProgress(tokens: tokens, fraction: Double(step) / 20)
            let sum = p.reduce(0, +)
            XCTAssertGreaterThanOrEqual(sum, last)
            last = sum
        }
    }

    private func lines(_ times: [Double], texts: [String]? = nil) -> [LyricLine] {
        times.enumerated().map { LyricLine(id: $0.offset, time: $0.element, text: texts?[$0.offset] ?? "line \($0.offset) of the song") }
    }

    func testALongGapAfterALineIsABreak() {
        let l = lines([10, 14, 40])
        // Line 1 starts at 14 and is sung for a few seconds; the break runs until 40.
        let inside = LineProgress.currentBreak(index: 1, in: l, at: 30)
        XCTAssertNotNil(inside)
        XCTAssertEqual(inside?.end, 40)
        XCTAssertGreaterThan(inside?.start ?? 0, 14)
        XCTAssertNil(LineProgress.currentBreak(index: 1, in: l, at: 14.5), "still being sung")
        XCTAssertNil(LineProgress.currentBreak(index: 0, in: l, at: 12), "a short gap is just a breath")
        XCTAssertNil(LineProgress.currentBreak(index: 2, in: l, at: 50), "nothing follows the last line")
    }

    func testTheWaitBeforeTheFirstLineIsABreak() {
        let l = lines([20, 24])
        let wait = LineProgress.currentBreak(index: nil, in: l, at: 8)
        XCTAssertEqual(wait?.start, 0)
        XCTAssertEqual(wait?.end, 20)
        XCTAssertNil(LineProgress.currentBreak(index: nil, in: lines([2, 6]), at: 1), "a short intro is not worth dots")
        XCTAssertNil(LineProgress.currentBreak(index: nil, in: [], at: 1))
    }

    func testBlankLinesAreLeftToTheNote() {
        let l = lines([10, 14, 60], texts: ["a line", "", "last"])
        XCTAssertNil(LineProgress.currentBreak(index: 1, in: l, at: 30))
    }

    func testAWordTimedLineBreaksAfterItsLastWord() {
        let words = [LyricWord(time: 10, text: "one "), LyricWord(time: 11, text: "two "), LyricWord(time: 12, text: "three")]
        let l = [LyricLine(id: 0, time: 10, text: "one two three", words: words), LyricLine(id: 1, time: 40, text: "next")]
        XCTAssertNil(LineProgress.currentBreak(index: 0, in: l, at: 12.2))
        XCTAssertEqual(LineProgress.currentBreak(index: 0, in: l, at: 20)?.start ?? 0, 12.6, accuracy: 0.001)
    }

    func testResyncShiftPutsTheClickedLineAtThePlayersTimeAndRemovesNoShiftNeeded() {
        // Nothing applied yet: the line is at 30 s, the player is at 32 s, the click came 0.25 s late.
        let first = LyricSync.shiftToLineUp(lineTime: 30, playerTime: 32, reaction: 0.25, trackShift: 0, totalShift: 0)
        XCTAssertEqual(first ?? -99, 1.75, accuracy: 0.001)
        // With that shift applied, the same click asks for no change.
        let again = LyricSync.shiftToLineUp(lineTime: 30, playerTime: 32, reaction: 0.25, trackShift: 1.75, totalShift: 1.75)
        XCTAssertEqual(again ?? -99, 1.75, accuracy: 0.001)
        // The lead and the global shift are counted in the total but not stored in the song's own.
        let withLead = LyricSync.shiftToLineUp(lineTime: 30, playerTime: 30.25, reaction: 0.25, trackShift: 0, totalShift: -0.3)
        XCTAssertEqual(withLead ?? -99, 0.3, accuracy: 0.001)
        // A line already on time needs no shift at all.
        XCTAssertNil(LyricSync.shiftToLineUp(lineTime: 30, playerTime: 30.25, reaction: 0.25, trackShift: 0, totalShift: 0))
        // Garbage in leaves the song's own shift alone.
        XCTAssertEqual(LyricSync.shiftToLineUp(lineTime: .nan, playerTime: 5, reaction: 0.25, trackShift: 0.5, totalShift: 0.5) ?? -99, 0.5, accuracy: 0.001)
    }

    func testTwoClicksFindTheShiftAndTheStretchOfALyricCopyThatDrifts() {
        // The lyrics run 1 % slower than the song: a line at 30 s is sung at 32.3 s, one at 200 s at 204 s
        // (a total shift of 2 s, of which 0.3 s is the lead and the global shift). Both clicks came 0.25 s late.
        let fit = LyricSync.fit(first: (line: 30, player: 32.55), second: (line: 200, player: 204.25), reaction: 0.25, others: 0.3)
        XCTAssertEqual(fit?.stretch ?? 0, 1.01, accuracy: 0.0001)
        XCTAssertEqual(fit?.track ?? -99, 1.7, accuracy: 0.001)
        // Two clicks that agree about a plain shift leave the stretch at exactly 1.
        let plain = LyricSync.fit(first: (line: 30, player: 32.25), second: (line: 200, player: 202.25), reaction: 0.25, others: 0)
        XCTAssertEqual(plain?.stretch, 1)
        XCTAssertEqual(plain?.track ?? -99, 2, accuracy: 0.001)
        // Clicks too close together, backwards, or asking for a wild stretch are not drift.
        XCTAssertNil(LyricSync.fit(first: (line: 30, player: 32), second: (line: 36, player: 38), reaction: 0.25, others: 0))
        XCTAssertNil(LyricSync.fit(first: (line: 30, player: 100), second: (line: 200, player: 50), reaction: 0.25, others: 0))
        XCTAssertNil(LyricSync.fit(first: (line: 30, player: 32), second: (line: 200, player: 300), reaction: 0.25, others: 0))
        XCTAssertNil(LyricSync.fit(first: (line: .nan, player: 32), second: (line: 200, player: 202), reaction: 0.25, others: 0))
    }

    func testStretchingLinesScalesLinesAndWordsAndLeavesNoStretchAlone() {
        let lines = [
            LyricLine(id: 0, time: 10, text: "a", words: [LyricWord(time: 10, text: "a1"), LyricWord(time: 11, text: "a2")]),
            LyricLine(id: 1, time: 100, text: "b"),
        ]
        let scaled = LyricSync.stretched(lines, by: 1.02)
        XCTAssertEqual(scaled[0].time, 10.2, accuracy: 0.0001)
        XCTAssertEqual(scaled[0].words[1].time, 11.22, accuracy: 0.0001)
        XCTAssertEqual(scaled[1].time, 102, accuracy: 0.0001)
        XCTAssertEqual(scaled.map(\.id), [0, 1])
        XCTAssertEqual(scaled[1].text, "b")
        XCTAssertEqual(LyricSync.stretched(lines, by: 1), lines)
        XCTAssertEqual(LyricSync.stretched(lines, by: .nan), lines)
        XCTAssertEqual(LyricSync.stretched(lines, by: 5), lines)
    }

    func testIntroGuessNoticesAVideoThatOutlastsItsLyrics() {
        // E85 by Don Toliver: the lyrics are timed for the 2:33 album track and end with an empty
        // line at 152.26 s; the official video is 178 s long.
        let ending = [LyricLine(id: 0, time: 0.03, text: "(I love, I lo-)"), LyricLine(id: 1, time: 152.26, text: "")]
        XCTAssertEqual(LyricSync.introGuess(lines: ending, duration: 178), 25)
        // A last line that is sung is given four seconds before the gap counts.
        let sung = [LyricLine(id: 0, time: 10, text: "a"), LyricLine(id: 1, time: 150, text: "last words")]
        XCTAssertEqual(LyricSync.introGuess(lines: sung, duration: 178), 23)
        // An ordinary outro is not an intro.
        XCTAssertNil(LyricSync.introGuess(lines: ending, duration: 165))
        XCTAssertNil(LyricSync.introGuess(lines: sung, duration: 165))
        // A video five minutes longer is another recording altogether.
        XCTAssertNil(LyricSync.introGuess(lines: ending, duration: 152 + 300))
        // Nothing to go by.
        XCTAssertNil(LyricSync.introGuess(lines: [], duration: 178))
        XCTAssertNil(LyricSync.introGuess(lines: ending, duration: 0))
        XCTAssertNil(LyricSync.introGuess(lines: ending, duration: .nan))
    }
}
