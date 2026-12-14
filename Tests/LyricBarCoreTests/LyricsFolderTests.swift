// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class LyricsFolderTests: XCTestCase {
    private var folder: URL!
    private let query = TrackQuery(title: "Night Song", artist: "Band", album: "", duration: 200)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("lyricbar-folder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ name: String, _ text: String, in dir: URL? = nil) throws {
        let directory = dir ?? folder!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try text.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private let timed = "[00:01.00]one\n[00:05.00]two\n[00:09.00]three"

    func testFileNamesAreSafe() {
        XCTAssertEqual(LyricsFolder.fileName(title: "Back In Black", artist: "AC/DC"), "AC DC - Back In Black.lrc")
        XCTAssertEqual(LyricsFolder.fileName(title: "What?: a \"song\"", artist: ""), "What a song.lrc")
        XCTAssertEqual(LyricsFolder.fileName(title: "", artist: ""), "lyrics.lrc")
        XCTAssertLessThanOrEqual(LyricsFolder.fileName(title: String(repeating: "x", count: 400), artist: "").count, 124)
    }

    func testAFileNamedForTheSongIsUsed() throws {
        try write("Band - Night Song.lrc", timed)
        let record = try XCTUnwrap(LyricsFolder.find(in: folder, for: query))
        XCTAssertEqual(record.id, LyricsFolder.recordID)
        XCTAssertTrue(record.hasSynced)
        XCTAssertEqual(LyricSourceName.name(forRecordID: record.id), "your lyrics folder")
    }

    func testEitherOrderAndTheTitleAloneWork() throws {
        try write("Night Song - Band.lrc", timed)
        XCTAssertNotNil(LyricsFolder.find(in: folder, for: query))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Night Song - Band.lrc"))
        try write("night song.lrc", timed)
        XCTAssertNotNil(LyricsFolder.find(in: folder, for: query))
    }

    func testAnotherSongOrArtistIsNotUsed() throws {
        try write("Band - Day Song.lrc", timed)
        try write("Other - Night Song.lrc", timed)
        XCTAssertNil(LyricsFolder.find(in: folder, for: query))
    }

    func testAFolderOneLevelDownIsLookedIn() throws {
        try write("Night Song.lrc", timed, in: folder.appendingPathComponent("Band", isDirectory: true))
        XCTAssertNotNil(LyricsFolder.find(in: folder, for: query))
    }

    func testTheNameWithTheArtistBeatsTheTitleAlone() throws {
        try write("Night Song.lrc", "[00:01.00]plain title\n[00:05.00]x\n[00:09.00]y")
        try write("Band - Night Song.lrc", "[00:01.00]artist and title\n[00:05.00]x\n[00:09.00]y")
        let record = try XCTUnwrap(LyricsFolder.find(in: folder, for: query))
        XCTAssertTrue(record.syncedLyrics?.contains("artist and title") == true)
    }

    func testPlainTextFilesWork() throws {
        try write("Band - Night Song.txt", "just words\nmore words")
        let record = try XCTUnwrap(LyricsFolder.find(in: folder, for: query))
        XCTAssertFalse(record.hasSynced)
        XCTAssertTrue(record.hasPlainText)
    }

    func testAnEmptyFileIsNothing() throws {
        try write("Band - Night Song.lrc", "  \n")
        XCTAssertNil(LyricsFolder.find(in: folder, for: query))
    }

    func testSavingWritesAFileThatIsReadBackAndNeverReplacesOne() throws {
        let record = LRCLIBRecord(id: 5, trackName: "Night Song", artistName: "Band", albumName: nil, duration: 200, instrumental: false, plainLyrics: nil, syncedLyrics: timed)
        XCTAssertTrue(LyricsFolder.save(record, title: "Night Song", artist: "Band", in: folder))
        let back = try XCTUnwrap(LyricsFolder.find(in: folder, for: query))
        XCTAssertEqual(LRC.parse(back.syncedLyrics ?? "").map(\.text), ["one", "two", "three"])
        // The person's own file stays.
        XCTAssertFalse(LyricsFolder.save(record, title: "Night Song", artist: "Band", in: folder))
        let plain = LRCLIBRecord(id: 6, trackName: nil, artistName: nil, albumName: nil, duration: nil, instrumental: false, plainLyrics: "words", syncedLyrics: nil)
        XCTAssertFalse(LyricsFolder.save(plain, title: "Other", artist: "Band", in: folder), "only timed lyrics are saved")
    }
}
