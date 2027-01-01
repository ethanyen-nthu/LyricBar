// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class SongListReaderTests: XCTestCase {
    private func read(_ lines: [String], _ title: String = "My playlist") -> [String] {
        SongListReader.read(lines, videoTitle: title).songs.map { "\($0.title) / \($0.artist)" }
    }

    func testSongFirstWhenTheSingersComeBack() {
        let list = ["paper moon - aster", "low tide - bay", "night ferry - aster", "glass - cove", "red kite - bay", "slow rain - aster"]
        XCTAssertEqual(read(list).first, "paper moon / aster")
        XCTAssertEqual(read(list).last, "slow rain / aster")
        // And the usual way round.
        let usual = ["Aster - Paper Moon", "Bay - Low Tide", "Aster - Night Ferry", "Cove - Glass", "Bay - Red Kite", "Aster - Slow Rain"]
        XCTAssertEqual(read(usual).first, "Paper Moon / Aster")
        XCTAssertTrue(SongListReader.read(usual, videoTitle: "x").orderIsSure)
    }

    func testSeveralSingersStandOnTheSingersSide() {
        XCTAssertEqual(read(["PAPER MOON — Aster, Bay", "LOW TIDE - Slowed — Cove", "GLASS — Dune, Elm, Fir", "KITE — Aster"])[0], "PAPER MOON / Aster, Bay")
        XCTAssertEqual(read(["PAPER MOON — Aster, Bay", "LOW TIDE - Slowed — Cove", "GLASS — Dune, Elm, Fir", "KITE — Aster"])[1], "LOW TIDE - Slowed / Cove")
    }

    func testATranslationIsNotASinger() {
        let reading = SongListReader.read(["月船 - (Moon Boat)", "硝子 - (Glass)", "夜雨 - (Night Rain)"], videoTitle: "someone medley")
        XCTAssertEqual(reading.songs.map(\.title), ["月船", "硝子", "夜雨"])
        XCTAssertFalse(reading.namesSingers)
        XCTAssertEqual(reading.songs[0].others.first?.title, "Moon Boat")
    }

    func testASingerEveryLineStartsWith() {
        XCTAssertEqual(read(["Lantern Hours Night Ferry", "Lantern Hours Paper Moon", "Lantern Hours Glass"]), ["Night Ferry / Lantern Hours", "Paper Moon / Lantern Hours", "Glass / Lantern Hours"])
    }

    func testNumbersThatOnlyCount() {
        XCTAssertEqual(read(["1 Paper Moon - Aster & Bay", "2 Low Tide - Cove, Dune", "3 Glass - Elm & Fir"]), ["Paper Moon / Aster & Bay", "Low Tide / Cove, Dune", "Glass / Elm & Fir"])
        // A song that starts with a number keeps it.
        XCTAssertEqual(read(["99 Kites", "Low Tide", "7 Rivers"]).first, "99 Kites / ")
    }

    func testBracketsMarksAndEndTimes() {
        XCTAssertEqual(read(["某甲 某乙《紙月亮》", "某丙《退潮》", "某丁《夜渡》"])[0], "紙月亮 / 某甲 某乙")
        XCTAssertEqual(read(["紙月亮＿某甲 / 某乙", "退潮＿某丙 / 某甲", "夜渡＿某丁 / 某乙"])[0], "紙月亮 / 某甲 / 某乙")
        XCTAssertEqual(SongListReader.clean("🎵 aster - paper moon 7:25"), "aster - paper moon")
    }

    func testWhoseSongsAVideoHolds() {
        XCTAssertEqual(SongListReader.singersNamed(in: "Best of Lantern Hours Playlist 🎶 Greatest Hits", channel: "").first, "Lantern Hours")
        XCTAssertTrue(SongListReader.singersNamed(in: "某某某最好聽的20首歌曲", channel: "").contains("某某某"))
        XCTAssertTrue(SongListReader.singersNamed(in: "【作業用】ASTER 全曲 メドレー 最新", channel: "").contains("ASTER"))
    }

    private struct Shelf: LyricsSource {
        var songs: [(String, String)]
        func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { nil }
        func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] {
            songs.enumerated().filter { $0.element.0.lowercased() == title?.lowercased() && $0.element.1.lowercased() == artist?.lowercased() }
                .map { LRCLIBRecord(id: $0.offset + 1, trackName: $0.element.0, artistName: $0.element.1, duration: 200, syncedLyrics: "[00:01.00]la") }
        }
    }

    func testTheDatabaseSettlesWhatTheListLeavesOpen() async {
        let source = Shelf(songs: [("Kite", "Aster"), ("Glass", "Bay"), ("Tide", "Cove"), ("Ferry", "Dune")])
        // Nothing in these four lines says which side is which.
        let open = SongListReader.read(["Kite - Aster", "Glass - Bay", "Tide - Cove", "Ferry - Dune"], videoTitle: "mix")
        XCTAssertFalse(open.orderIsSure)
        let settled = await SongListReader.settle(open, videoTitle: "mix", channel: "", source: source)
        XCTAssertEqual(settled.songs.map(\.artist), ["Aster", "Bay", "Cove", "Dune"])
        // No singer in the list, one in the title.
        let one = Shelf(songs: [("Kite", "Aster"), ("Glass", "Aster"), ("Tide", "Aster")])
        let bare = SongListReader.read(["Kite", "Glass", "Tide"], videoTitle: "Best of Aster Playlist")
        let named = await SongListReader.settle(bare, videoTitle: "Best of Aster Playlist", channel: "", source: one)
        XCTAssertEqual(named.songs.map(\.artist), ["Aster", "Aster", "Aster"])
    }

    func testASongFoundByNameHasToBeTheOneOnTheList() {
        let song = ListedSong(title: "Get You The Moon", artist: "Aster")
        func record(_ title: String, _ artist: String, _ length: Double) -> LRCLIBRecord { LRCLIBRecord(id: 1, trackName: title, artistName: artist, duration: length, syncedLyrics: "[00:01.00]la") }
        XCTAssertFalse(LyricsProvider.isListed(record("Get You", "Bay", 228), song, length: 228))
        XCTAssertFalse(LyricsProvider.isListed(record("Get You The Moon", "Bay", 228), song, length: 228))
        XCTAssertTrue(LyricsProvider.isListed(record("Get You The Moon (Slowed)", "Aster, Bay", 250), song, length: 228))
        XCTAssertTrue(LyricsProvider.isListed(record("Paper Moon", "Bay", 201), ListedSong(title: "Paper Moon", artist: ""), length: 200))
        XCTAssertFalse(LyricsProvider.isListed(record("Paper Moon", "Bay", 240), ListedSong(title: "Paper Moon", artist: ""), length: 200))
        func other(_ by: String, _ wanted: String) -> Bool { LyricsProvider.isBySomeoneElse(record("x", by, 1), than: wanted) }
        XCTAssertTrue(other("Bay", "Aster"))
        XCTAssertTrue(other("某乙", "某甲"))
        XCTAssertFalse(other("Aster, Bay", "Bay & Cove"))
        XCTAssertFalse(other("Astér", "Aster"))
        XCTAssertFalse(other("某乙", "Aster"), "a singer can have a name in each script")
        XCTAssertTrue(LyricsProvider.isAnotherSong(record("只談風月", "某甲", 1), than: "一生一世"))
        XCTAssertFalse(LyricsProvider.isAnotherSong(record("Paper Moon", "Aster", 1), than: "papermoon (slowed)"))
        XCTAssertFalse(LyricsProvider.isAnotherSong(record("Moon Boat", "Aster", 1), than: "月船"))
        XCTAssertEqual(SongListReader.clean("K!te H!gh"), "Kite High")
        XCTAssertEqual(SpeedVariant.plainTitle("AURA (super slowed + reverb)"), "AURA")
    }

    func testAppleMusicSaysWhichRecordingALineNames() {
        let data = Data(#"{"results":[{"trackId":1,"trackName":"Paper Moon (Karaoke Version)","artistName":"Sing Along","trackTimeMillis":200000},{"trackId":2,"trackName":"Paper Moon","artistName":"Bay","trackTimeMillis":300000},{"trackId":3,"trackName":"Paper Moon (feat. Cove)","artistName":"Aster","trackTimeMillis":204000}]}"#.utf8)
        let bare = AppleSongNames.recording(in: data, title: "Paper Moon", artist: "", line: "Paper Moon", length: 200)
        XCTAssertEqual(bare?.artist, "Aster")
        XCTAssertEqual(bare?.duration, 204)
        // A mix that plays half of it: the singer decides, not the length.
        XCTAssertEqual(AppleSongNames.recording(in: data, title: "Paper Moon", artist: "Bay", line: "Bay - Paper Moon", length: 110)?.duration, 300)
        // Nothing divides the two names in the line.
        XCTAssertEqual(AppleSongNames.recording(in: data, title: "Aster Paper Moon", artist: "", line: "Aster Paper Moon", length: 110)?.artist, "Aster")
        XCTAssertNil(AppleSongNames.recording(in: data, title: "Paper Moon", artist: "Dune", line: "Dune - Paper Moon", length: 200))
    }
}
