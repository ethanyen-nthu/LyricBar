// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

private let times: [Double] = [12.5, 20.0, 27.5, 35.0, 42.5, 50.0, 57.5, 65.0, 72.5, 80.0, 87.5, 95.0]

private func vocalCopy(_ id: Int, title: String = "Song", length: Double = 200) -> LRCLIBRecord {
    let text = times.enumerated().map { index, time in
        String(format: "[%02d:%05.2f]line %d", Int(time) / 60, time.truncatingRemainder(dividingBy: 60), index)
    }.joined(separator: "\n")
    return LRCLIBRecord(id: id, trackName: title, artistName: "Artist", albumName: nil, duration: length, plainLyrics: nil, syncedLyrics: text)
}

private struct VersionStub: LyricsSource {
    let all: [LRCLIBRecord]
    func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { all.first { $0.trackName == q.title } }
    func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] { all }
}

final class SongVersionTests: XCTestCase {
    func testTitlesThatSayInstrumental() {
        for title in ["Song (Instrumental)", "Song - Instrumental Version", "Artist - Song [Inst.]", "歌名 (伴奏)", "Song (Off Vocal)", "Song (off-vocal ver.)", "歌名 纯音乐版", "歌名 (オフボーカル)"] {
            XCTAssertTrue(SongVersion.isInstrumental(title), title)
        }
    }

    func testTitlesThatDoNot() {
        for title in ["Song", "Song (Karaoke Version)", "Song (Acoustic)", "Instrumentalist - Song", "Song (Live)", "Inspector Gadget"] {
            XCTAssertFalse(SongVersion.isInstrumental(title), title)
        }
    }

    func testARecordIsInstrumentalWhenFlaggedOrNamedSo() {
        XCTAssertTrue(SongVersion.isInstrumental(LRCLIBRecord(id: 1, trackName: "Song", instrumental: true)))
        XCTAssertTrue(SongVersion.isInstrumental(vocalCopy(2, title: "Song (Instrumental)")))
        XCTAssertFalse(SongVersion.isInstrumental(vocalCopy(3)))
    }

    func testAnInstrumentalTrackDoesNotGetTheSungLyrics() async throws {
        let copies = (1...5).map { vocalCopy($0) }
        let query = TrackQuery(title: "Song (Instrumental)", artist: "Artist", album: "", duration: 200)
        let result = try await LyricsProvider(client: VersionStub(all: copies)).lookup(query)
        let record = try XCTUnwrap(result.record)
        XCTAssertEqual(record.instrumental, true)
        XCTAssertFalse(record.hasSynced)
        XCTAssertTrue(try XCTUnwrap(Lyrics.make(from: record, duration: 200, allowUnsynced: true)).isInstrumental)
        XCTAssertTrue(result.trace.contains { $0.contains("instrumental") })
    }

    func testAnInstrumentalTrackWithNothingFoundIsStillInstrumental() async throws {
        let query = TrackQuery(title: "Song (Instrumental)", artist: "Artist", album: "", duration: 200)
        let result = try await LyricsProvider(client: VersionStub(all: [])).lookup(query)
        XCTAssertEqual(result.record?.instrumental, true)
    }

    func testACopyThatIsItselfTheInstrumentalIsKept() async throws {
        let flagged = LRCLIBRecord(id: 9, trackName: "Song (Instrumental)", artistName: "Artist", albumName: nil, duration: 200, instrumental: true)
        let query = TrackQuery(title: "Song (Instrumental)", artist: "Artist", album: "", duration: 200)
        let result = try await LyricsProvider(client: VersionStub(all: [flagged])).lookup(query)
        XCTAssertEqual(result.record?.id, 9)
    }

    func testAnOrdinaryTrackStillGetsItsLyrics() async throws {
        let copies = (1...5).map { vocalCopy($0) }
        let query = TrackQuery(title: "Song", artist: "Artist", album: "", duration: 200)
        let result = try await LyricsProvider(client: VersionStub(all: copies)).lookup(query)
        XCTAssertTrue(result.record?.hasSynced == true)
    }

    func testAnInstrumentalVideoIsNotTheSongInItsVocalLyrics() {
        let record = vocalCopy(1)
        let instrumental = YouTubeTitle.VideoText(title: "Artist - Song (Instrumental)", channel: "Artist")
        let ordinary = YouTubeTitle.VideoText(title: "Artist - Song (Official Video)", channel: "Artist")
        XCTAssertNil(YouTubeTitle.score(record, for: instrumental, duration: 200))
        XCTAssertNil(YouTubeTitle.studioFit(record, for: instrumental, duration: 230))
        XCTAssertFalse(YouTubeTitle.isSong(record, in: instrumental))
        XCTAssertNotNil(YouTubeTitle.score(record, for: ordinary, duration: 200))
    }

    func testAnInstrumentalCopyOfTheSameLengthIsUsedForAnInstrumentalTrack() async throws {
        let offVocal = vocalCopy(20, title: "Song (Inst.)", length: 202)
        let copies = (1...5).map { vocalCopy($0) } + [offVocal]
        // The search turns up the ordinary copies too, and they are closer to the length; the instrumental one wins.
        let query = TrackQuery(title: "Song (Instrumental)", artist: "Artist", album: "", duration: 200)
        let result = try await LyricsProvider(client: VersionStub(all: copies)).lookup(query)
        XCTAssertEqual(result.record?.id, 20)
    }

    func testAnInstrumentalCopyOfAnotherLengthIsNotUsed() async throws {
        let offVocal = vocalCopy(20, title: "Song (Inst.)", length: 290)
        let copies = (1...5).map { vocalCopy($0) } + [offVocal]
        let query = TrackQuery(title: "Song (Instrumental)", artist: "Artist", album: "", duration: 200)
        let result = try await LyricsProvider(client: VersionStub(all: copies)).lookup(query)
        XCTAssertEqual(result.record?.instrumental, true)
        XCTAssertNotEqual(result.record?.id, 20)
    }

    func testAnotherSongsInstrumentalIsNotUsed() async throws {
        let other = vocalCopy(30, title: "Different Song (Instrumental)", length: 200)
        let copies = (1...5).map { vocalCopy($0) } + [other]
        let query = TrackQuery(title: "Song - Instrumental", artist: "Artist", album: "", duration: 200)
        let result = try await LyricsProvider(client: VersionStub(all: copies)).lookup(query)
        XCTAssertEqual(result.record?.instrumental, true)
    }
}
