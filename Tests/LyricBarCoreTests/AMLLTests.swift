// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// A made-up lyric file in the shape AMLL TTML DB uses: word spans with times, a space between English
/// words and none between Chinese ones, a backing vocal, a translation and a romanisation that are left out.
private let ttml = """
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" xmlns:amll="http://www.example.com/ns/amll"><head><metadata xmlns=""><amll:meta key="musicName" value="Night Song"/></metadata></head><body dur="02:03.000"><div xmlns="">
<p begin="00:10.000" end="00:13.000" ttm:agent="v1"><span begin="00:10.000" end="00:10.500">Hello</span> <span begin="00:10.500" end="00:11.000">dark</span> <span begin="00:11.000" end="00:13.000">room</span></p>
<p begin="00:14.000" end="00:16.000"><span begin="00:14.000" end="00:14.500">你</span><span begin="00:14.500" end="00:15.000">好</span><span ttm:role="x-translation" xml:lang="en">hello</span><span ttm:role="x-roman">ni hao</span></p>
<p begin="1:00.250" end="1:02.000"><span begin="1:00.250" end="1:01.000">One</span> <span begin="1:01.000" end="1:02.000">more</span><span ttm:role="x-bg"><span begin="1:01.200" end="1:01.800">(ooh)</span></span></p>
<p begin="02:00.000" end="02:03.000"><span begin="02:00.000" end="02:01.000">Last</span> <span begin="02:01.000" end="02:03.000">line</span></p>
</div></body></tt>
"""

/// An index of 120 other songs (the store refuses anything smaller, as that is not the index) and these.
private func indexData(_ lines: [String]) -> Data {
    var all = (0..<120).map {
        "{\"metadata\":[[\"musicName\",[\"Filler \($0)\"]],[\"artists\",[\"Nobody \($0)\"]]],\"rawLyricFile\":\"170000000\($0)-9-f\($0).ttml\"}"
    }
    all += lines
    return Data(all.joined(separator: "\n").utf8)
}

private let songLines = [
    #"{"metadata":[["musicName",["Night Song"]],["artists",["The Band"]],["spotifyId",["sp1"]]],"rawLyricFile":"1700000000000-1-aaaa.ttml"}"#,
    #"{"metadata":[["musicName",["Night Song"]],["artists",["The Band"]],["spotifyId",["sp1"]]],"rawLyricFile":"1800000000000-1-bbbb.ttml"}"#,
    #"{"metadata":[["musicName",["晴空"]],["artists",["周杰伦"]]],"rawLyricFile":"1700000000001-1-cccc.ttml"}"#,
    #"{"metadata":[["musicName",["Night Song (Live)"]],["artists",["The Band"]]],"rawLyricFile":"1700000000002-1-dddd.ttml"}"#,
    "this is not json",
    #"{"nothing":1}"#,
]

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [String] = []
    func add(_ url: String) { lock.lock(); urls.append(url); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return urls }
}

final class AMLLTests: XCTestCase {
    private func query(_ title: String = "Night Song", _ artist: String = "The Band", duration: Double = 150, id: String = "") -> TrackQuery {
        TrackQuery(title: title, artist: artist, album: "", duration: duration, spotifyID: id)
    }

    private func source(files: [String: String] = [:], calls: Calls = Calls(), index: Data? = nil, store: AMLLIndexStore = AMLLIndexStore()) -> AMLLSource {
        let data = index ?? indexData(songLines)
        return AMLLSource(fetch: { request in
            let url = request.url!.absoluteString
            calls.add(url)
            if url == AMLL.indexURL.absoluteString { return data }
            if let name = url.split(separator: "/").last, let body = files[String(name)] { return Data(body.utf8) }
            throw LyricsError.invalidResponse
        }, store: store)
    }

    // MARK: Reading a file

    func testEveryWordKeepsItsTimeAndTheExtraVoicesAreLeftOut() throws {
        let result = try XCTUnwrap(AMLLFile.parse(Data(ttml.utf8)))
        XCTAssertEqual(result.lineCount, 4)
        XCTAssertEqual(result.lastEnd, 123, accuracy: 0.001)
        let lines = LRC.parse(result.lrc)
        XCTAssertEqual(lines.map(\.text), ["Hello dark room", "你好", "One more", "Last line"], result.lrc)
        XCTAssertEqual(lines[0].words.map(\.text), ["Hello ", "dark ", "room"])
        XCTAssertEqual(lines[0].words.map { ($0.time * 100).rounded() / 100 }, [10.0, 10.5, 11.0])
        XCTAssertEqual(lines[1].words.map(\.text), ["你", "好"])
        XCTAssertEqual(lines[1].words[1].time, 14.5, accuracy: 0.001)
        XCTAssertEqual(lines[2].time, 60.25, accuracy: 0.001)
        XCTAssertEqual(lines[2].words.map { ($0.time * 100).rounded() / 100 }, [60.25, 61.0])
    }

    func testTimesAreReadInEveryWayTheyAreWritten() throws {
        XCTAssertEqual(try XCTUnwrap(AMLLFile.seconds("01:02.345")), 62.345, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(AMLLFile.seconds("1:02:03.5")), 3723.5, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(AMLLFile.seconds("62.345")), 62.345, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(AMLLFile.seconds("62.5s")), 62.5, accuracy: 0.0001)
        XCTAssertNil(AMLLFile.seconds("soon"))
        XCTAssertNil(AMLLFile.seconds("-3"))
    }

    func testAFileWithTooFewLinesOrNotXMLIsRefused() {
        XCTAssertNil(AMLLFile.parse(Data("<tt><body><div><p begin=\"1\"><span begin=\"1\" end=\"2\">a</span></p></div></body></tt>".utf8)))
        XCTAssertNil(AMLLFile.parse(Data("404: Not Found".utf8)))
    }

    func testWordsThatGoBackInTimeAreHeldAtTheLastTime() throws {
        let odd = """
        <tt><body><div>
        <p begin="00:10.000"><span begin="00:10.000" end="00:11.000">a</span> <span begin="00:09.000" end="00:12.000">b</span></p>
        <p begin="00:08.000"><span begin="00:08.000" end="00:09.000">c</span> <span begin="00:09.000" end="00:09.500">d</span></p>
        <p begin="00:20.000"><span begin="00:20.000" end="00:21.000">e</span> <span begin="00:21.000" end="00:22.000">f</span></p>
        </div></body></tt>
        """
        let lines = LRC.parse(try XCTUnwrap(AMLLFile.parse(Data(odd.utf8))).lrc)
        XCTAssertEqual(lines.count, 3)
        // Sorted by time, and a word is never earlier than the one before it.
        XCTAssertEqual(lines.map(\.time), lines.map(\.time).sorted())
        for line in lines { XCTAssertEqual(line.words.map(\.time), line.words.map(\.time).sorted()) }
    }

    // MARK: The index

    func testTheIndexSkipsLinesThatAreNotSongs() {
        let index = AMLLIndex.parse(indexData(songLines))
        XCTAssertEqual(index.entries.count, 124)
    }

    func testNewestFileComesFirstAndOtherVersionsAreNotMixedIn() {
        let index = AMLLIndex.parse(indexData(songLines))
        XCTAssertEqual(index.matches(for: query()).map(\.entry.file), ["1800000000000-1-bbbb.ttml", "1700000000000-1-aaaa.ttml"])
        XCTAssertEqual(index.matches(for: query("Night Song (Live)")).map(\.entry.file), ["1700000000002-1-dddd.ttml"])
    }

    func testSpotifyNumberFindsTheRecordingEvenWhenTheNamesDiffer() {
        let index = AMLLIndex.parse(indexData(songLines))
        let found = index.matches(for: query("Another Title", "Somebody", id: "sp1"))
        XCTAssertEqual(found.map(\.entry.file), ["1800000000000-1-bbbb.ttml", "1700000000000-1-aaaa.ttml"])
        XCTAssertTrue(found.allSatisfy(\.byID))
        XCTAssertTrue(index.matches(for: query()).allSatisfy { !$0.byID })
    }

    func testEitherChineseScriptFindsTheSong() {
        let index = AMLLIndex.parse(indexData(songLines))
        XCTAssertEqual(index.matches(for: query("晴空", "周杰倫")).map(\.entry.file), ["1700000000001-1-cccc.ttml"])
        XCTAssertEqual(index.matches(for: query("晴空", "Jay Chou 周杰伦")).count, 1)
    }

    func testNoArtistOrAnotherArtistFindsNothing() {
        let index = AMLLIndex.parse(indexData(songLines))
        XCTAssertTrue(index.matches(for: query("Night Song", "")).isEmpty)
        XCTAssertTrue(index.matches(for: query("Night Song", "Someone Else")).isEmpty)
        XCTAssertTrue(index.matches(for: query("Night Song", "B")).isEmpty, "one letter inside a name is not the same artist")
    }

    func testEntriesCanNameSeveralArtists() {
        XCTAssertEqual(AMLLIndex.artistKeys("Hebe Tien, A-Mei & Jay"), ["hebetien", "amei", "jay"])
    }

    // MARK: The source

    func testTheSongIsFoundAndReadBack() async throws {
        let src = source(files: ["1800000000000-1-bbbb.ttml": ttml])
        let found = await src.find(query())
        let record = try XCTUnwrap(found)
        XCTAssertEqual(LyricSourceName.name(forRecordID: record.id), "AMLL TTML DB")
        XCTAssertEqual(record.trackName, "Night Song")
        XCTAssertNil(record.duration)
        XCTAssertEqual(LRC.parse(try XCTUnwrap(record.syncedLyrics)).count, 4)
        XCTAssertTrue(WordTimingUpgrade.hasWords(record))
    }

    func testASongThatEndsFarBeforeOrAfterTheRecordingIsTurnedAway() async {
        let src = source(files: ["1800000000000-1-bbbb.ttml": ttml, "1700000000000-1-aaaa.ttml": ttml])
        let early = await src.find(query(duration: 300))
        let late = await src.find(query(duration: 100))
        XCTAssertNil(early, "the lyrics end 3 minutes before the recording does: another version")
        XCTAssertNil(late, "the lyrics end after the recording does")
    }

    func testSpotifysNumberNeedsNoLengthCheckAndAnUnknownLengthPasses() async {
        let src = source(files: ["1800000000000-1-bbbb.ttml": ttml])
        let byID = await src.find(query("Night Song", "The Band", duration: 300, id: "sp1"))
        let unknown = await src.find(query(duration: 0))
        XCTAssertNotNil(byID)
        XCTAssertNotNil(unknown)
    }

    func testABrokenNewestFileFallsBackToTheOlderOne() async throws {
        let calls = Calls()
        let src = source(files: ["1800000000000-1-bbbb.ttml": "<html>oops", "1700000000000-1-aaaa.ttml": ttml], calls: calls)
        let found = await src.find(query())
        let record = try XCTUnwrap(found)
        XCTAssertEqual(record.id, AMLL.recordID(for: "1700000000000-1-aaaa.ttml"))
        XCTAssertEqual(calls.all.filter { $0.hasSuffix(".ttml") }.count, 2)
    }

    func testAnUnreachableIndexMeansNothingFound() async {
        let src = AMLLSource(fetch: { _ in throw LyricsError.invalidResponse }, store: AMLLIndexStore())
        let found = await src.find(query())
        XCTAssertNil(found)
    }

    func testAFileNameThatIsNotAPlainNameIsNeverRequested() {
        XCTAssertNil(AMLL.fileURL("../../secrets.ttml"))
        XCTAssertNil(AMLL.fileURL("a/b.ttml"))
        XCTAssertNil(AMLL.fileURL("a.txt"))
        XCTAssertNotNil(AMLL.fileURL("1730652389036-69615623-d1511ea9.ttml"))
    }

    func testEachSourceKeepsItsOwnName() {
        XCTAssertEqual(LyricSourceName.name(forRecordID: AMLL.recordID(for: "x.ttml")), "AMLL TTML DB")
        XCTAssertEqual(LyricSourceName.name(forRecordID: LyricSourceName.betterLyricsBase - 123_456), "Better Lyrics")
        XCTAssertEqual(LyricSourceName.name(forRecordID: LyricSourceName.kugouBase - 123_456), "Kugou")
        XCTAssertEqual(LyricSourceName.name(forRecordID: 42), "LRCLIB #42")
    }

    func testSpedUpOrSlowedUploadsAreNotGivenTheOriginalsLyricsByName() {
        let index = AMLLIndex.parse(indexData(songLines))
        for title in ["Night Song (slowed + reverb)", "Night Song sped up", "Night Song - Nightcore", "Night Song karaoke"] {
            XCTAssertTrue(index.matches(for: query(title)).isEmpty, title)
        }
        // Spotify's number is the recording itself, so it still finds the song.
        XCTAssertFalse(index.matches(for: query("Night Song (slowed + reverb)", id: "sp1")).isEmpty)
    }

    // MARK: Before LRCLIB

    func testHandTimedLyricsWinOverLRCLIBsCopyAndLRCLIBIsUsedWhenThereAreNone() async throws {
        let copy = LRCLIBRecord(id: 7, trackName: "Night Song", artistName: "The Band", duration: 150,
                                syncedLyrics: "[00:01.00]one\n[00:05.00]two\n[00:09.00]three")
        let provider = LyricsProvider(client: AMLLStubLRCLIB(record: copy))
        let hand = source(files: ["1800000000000-1-bbbb.ttml": ttml])
        let won = try await provider.lookup(query(), first: hand)
        XCTAssertEqual(won.record.map { LyricSourceName.name(forRecordID: $0.id) }, "AMLL TTML DB")
        XCTAssertTrue(won.trace.first?.contains("timed by hand") ?? false)
        let without = try await provider.lookup(query("Other Song", "Other Band"), first: hand)
        XCTAssertEqual(without.record?.id, 7)
    }

    // MARK: Keeping the index

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("amll-test-\(UUID().uuidString)").appendingPathComponent("index.jsonl")
    }

    func testAFreshCopyOnDiskIsUsedWithoutAskingTheNetwork() async throws {
        let file = temporaryFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try indexData(songLines).write(to: file)
        let calls = Calls()
        let src = source(calls: calls, store: AMLLIndexStore(cacheFile: file))
        _ = await src.find(query())
        XCTAssertFalse(calls.all.contains(AMLL.indexURL.absoluteString))
    }

    func testTheIndexIsFetchedOnceAndKept() async throws {
        let file = temporaryFile()
        let calls = Calls()
        let store = AMLLIndexStore(cacheFile: file)
        let src = source(files: ["1800000000000-1-bbbb.ttml": ttml], calls: calls, store: store)
        _ = await src.find(query())
        _ = await src.find(query())
        XCTAssertEqual(calls.all.filter { $0 == AMLL.indexURL.absoluteString }.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testAnOldCopyServesWhileTheNetworkIsDownAndAnErrorPageNeverReplacesIt() async throws {
        let file = temporaryFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let good = indexData(songLines)
        try good.write(to: file)
        // Ten days old, so it is stale.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-10 * 86_400)], ofItemAtPath: file.path)

        let calls = Calls()
        let down = AMLLSource(fetch: { request in
            calls.add(request.url!.absoluteString)
            throw LyricsError.invalidResponse
        }, store: AMLLIndexStore(cacheFile: file))
        let fromOld = await down.find(query(duration: 0))
        XCTAssertNil(fromOld, "no lyric file could be fetched")
        XCTAssertTrue(calls.all.contains { $0.hasSuffix(".ttml") }, "the old index was still searched")

        let errorPage = AMLLSource(fetch: { _ in Data("404: Not Found".utf8) }, store: AMLLIndexStore(cacheFile: file))
        _ = await errorPage.find(query())
        XCTAssertEqual(try Data(contentsOf: file), good, "an error page must not replace the index")
    }
}

private struct AMLLStubLRCLIB: LyricsSource {
    var record: LRCLIBRecord?
    func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { record }
    func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] { [] }
}
