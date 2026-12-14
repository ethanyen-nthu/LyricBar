// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// A database with a few timed copies of each song.
private struct FakeSource: LyricsSource {
    var records: [LRCLIBRecord]
    func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { nil }
    func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] {
        let wanted = YouTubeTitle.key(title ?? "")
        return records.filter { YouTubeTitle.key($0.trackName ?? "").hasPrefix(wanted) && (artist == nil || YouTubeTitle.key($0.artistName ?? "") == YouTubeTitle.key(artist ?? "")) }
    }
}

private func songRecord(_ id: Int, _ name: String, _ artist: String, _ length: Double) -> LRCLIBRecord {
    LRCLIBRecord(id: id, trackName: name, artistName: artist, albumName: nil, duration: length, plainLyrics: nil, syncedLyrics: "[00:01.00]one\n[00:05.00]two")
}

final class UntimedSongListTests: XCTestCase {
    private let jukebox = """
    Welcome to Jukebox 🎧
    Press play, let the vinyl spin, and get lost in The Weeknd.

    🎵 Tracklist
    Blinding Lights
    Starboy
    Die For You
    The Hills
    Save Your Tears
    Call Out My Name
    I Feel It Coming
    Can't Feel My Face

    Subscribe to Jukebox for more Rewind playlists 🤍
    Turn on notifications so you never miss the next one.

    #theweeknd #rewind #jukebox #playlist2026
    """

    func testNamesUnderATracklistHeading() {
        XCTAssertEqual(UntimedSongList.names(in: jukebox), [
            "Blinding Lights", "Starboy", "Die For You", "The Hills", "Save Your Tears", "Call Out My Name", "I Feel It Coming", "Can't Feel My Face",
        ])
    }

    /// The description of the video where this was reported, as YouTube's own page data holds it: the first two
    /// lines, a heading, the song names, and a call to subscribe.
    func testTheDescriptionOfARealMixIsReadAsEightSongs() {
        let real = "Welcome to Jukebox 🎧\nPress play, let the vinyl spin, and get lost in The Weeknd.\n\n🎵 Tracklist\nBlinding Lights\nStarboy\nDie For You\nThe Hills\nSave Your Tears\nCall Out My Name\nI Feel It Coming\nCan't Feel My Face\n\nSubscribe to Jukebox for more Rewind playlists 🤍"
        XCTAssertEqual(UntimedSongList.names(in: real)?.count, 8)
        // What the page's text alone gives (only the first lines of the description, cut at "more") is not a list.
        XCTAssertNil(UntimedSongList.names(in: "Welcome to Jukebox 🎧\nPress play, let the vinyl spin, and get lost in The Weeknd.\n…more\nPeople mentioned\nMusic\n7 songs"))
    }

    func testOtherWaysToHeadAListAreRecognised() {
        for heading in ["Songs in this mix:", "In this video:", "Song list", "Playlist", "Track list", "Songs:", "Lineup", "In this mix"] {
            let text = "Some mix of music\n\n\(heading)\nAlpha Song\nBeta Song\nGamma Song\n\nthanks for listening"
            XCTAssertEqual(UntimedSongList.names(in: text)?.count, 3, heading)
        }
    }

    func testNumberedAndBulletedLists() {
        XCTAssertEqual(UntimedSongList.names(in: "Songs:\n1. Alpha Song\n2. Beta Song\n3. Gamma Song\n\nthanks"), ["Alpha Song", "Beta Song", "Gamma Song"])
        XCTAssertEqual(UntimedSongList.names(in: "Intro text here\n\n1) One More Time\n2) Two Step\n3) Three Little Birds\n4) Four Seasons"),
                       ["One More Time", "Two Step", "Three Little Birds", "Four Seasons"])
        XCTAssertEqual(UntimedSongList.names(in: "歌單\n• 晴天\n• 七里香\n• 稻香"), ["晴天", "七里香", "稻香"])
    }

    func testPlainArtistDashSongLines() {
        let text = "Late night mix\n\nThe Weeknd - Starboy\nDrake - Passionfruit\nSZA - Kill Bill\nFrank Ocean - Nights\n\nfollow me"
        XCTAssertEqual(UntimedSongList.names(in: text), ["The Weeknd - Starboy", "Drake - Passionfruit", "SZA - Kill Bill", "Frank Ocean - Nights"])
        XCTAssertNil(UntimedSongList.names(in: "Credits\nMusic - A. Person\nVideo - B. Person\nThanks - everyone"), "three lines are not a list")
    }

    func testProseIsNotAList() {
        XCTAssertNil(UntimedSongList.names(in: "Thanks for watching, please subscribe.\nNew video every week.\nFollow me on socials."))
        XCTAssertNil(UntimedSongList.names(in: "Tracklist coming soon\nSubscribe\nLike"))
        XCTAssertNil(UntimedSongList.names(in: ""))
    }

    private let weeknd: [(String, Double)] = [
        ("Blinding Lights", 200), ("Starboy", 230), ("Die For You", 260), ("The Hills", 242),
        ("Save Your Tears", 215), ("Call Out My Name", 228), ("I Feel It Coming", 269), ("Can't Feel My Face", 215),
    ]

    private func database() -> FakeSource {
        var records: [LRCLIBRecord] = []
        var id = 1
        for (name, length) in weeknd {
            for jitter in [-1.0, 0, 1] { records.append(songRecord(id, name, "The Weeknd", length + jitter)); id += 1 }
            // A cover by someone else, with another length, for the first song.
            if id < 8 { records.append(songRecord(id, name, "Some Cover Band", length + 40)); id += 1 }
        }
        return FakeSource(records: records)
    }

    func testSongsAreLaidEndToEndByTheirLengths() async {
        let total = weeknd.map { $0.1 }.reduce(0, +)
        let names = UntimedSongList.names(in: jukebox) ?? []
        let result = await UntimedSongList.estimate(names: names, videoTitle: "[Rewind] the weeknd songs you'll never skip", duration: total, source: database())
        guard let entries = result.entries else { return XCTFail(result.note) }
        XCTAssertEqual(entries.count, 8)
        XCTAssertEqual(entries[0].start, 0)
        XCTAssertEqual(entries[1].start, 200, accuracy: 0.5)
        XCTAssertEqual(entries[2].start, 430, accuracy: 0.5)
        XCTAssertEqual(entries.last?.end ?? 0, total, accuracy: 0.01)
        XCTAssertTrue(entries.allSatisfy { $0.estimated })
        // The singer is the one most of the songs share, not the cover band.
        XCTAssertEqual(entries[0].text, "The Weeknd - Blinding Lights")
    }

    /// The video that was reported: eight songs that add up to about 1870 s inside 2086 s of video.
    func testTheReportedMixIsSplitAndSaidToBeRough() async {
        let names = UntimedSongList.names(in: jukebox) ?? []
        let result = await UntimedSongList.estimate(names: names, videoTitle: "[Rewind] the weeknd songs you'll never skip", duration: 2086, source: database())
        guard let entries = result.entries else { return XCTFail(result.note) }
        XCTAssertEqual(entries.count, 8)
        XCTAssertEqual(entries.first?.start ?? -1, 0)
        XCTAssertEqual(entries.last?.end ?? 0, 2086, accuracy: 0.01)
        XCTAssertTrue(result.note.contains("rough"), result.note)
    }

    func testAVideoThatDoesNotAddUpIsNotSplit() async {
        let names = UntimedSongList.names(in: jukebox) ?? []
        let result = await UntimedSongList.estimate(names: names, videoTitle: "mix", duration: 3000, source: database())
        XCTAssertNil(result.entries, result.note)
        XCTAssertTrue(result.note.contains("too far apart"), result.note)
    }

    func testAVideoWithSomeExtraTimeIsSplitAndSaidToBeRough() async {
        let total = weeknd.map { $0.1 }.reduce(0, +)
        let names = UntimedSongList.names(in: jukebox) ?? []
        let result = await UntimedSongList.estimate(names: names, videoTitle: "mix", duration: total * 1.12, source: database())
        guard let entries = result.entries else { return XCTFail(result.note) }
        XCTAssertEqual(entries.count, 8)
        XCTAssertEqual(entries.last?.end ?? 0, total * 1.12, accuracy: 0.01)
        XCTAssertTrue(result.note.contains("rough"), result.note)
        XCTAssertEqual(entries[1].start, 200 * 1.12, accuracy: 1)
    }

    func testMovingTheNearestStart() {
        let list = [
            TrackList.Entry(start: 0, end: 200, text: "A", estimated: true),
            TrackList.Entry(start: 200, end: 430, text: "B", estimated: true),
            TrackList.Entry(start: 430, end: 700, text: "C", estimated: true),
        ]
        let moved = TrackList.movingNearestStart(to: 225, in: list)
        XCTAssertEqual(moved?.index, 1)
        XCTAssertEqual(Array(moved?.entries.map { $0.start }.prefix(2) ?? []), [0, 225])
        // The guessed start after it moves in proportion to what is left of the video (430 → 443.5), and the end stays.
        XCTAssertEqual(moved?.entries[2].start ?? 0, 443.5, accuracy: 0.01)
        XCTAssertEqual(Array(moved?.entries.map { $0.end }.prefix(2) ?? []), [225, 443.5])
        XCTAssertEqual(moved?.entries.last?.end, 700)
        // Starts that were written in the description are not guessed, so they stay.
        let written = [
            TrackList.Entry(start: 0, end: 200, text: "A", estimated: true),
            TrackList.Entry(start: 200, end: 430, text: "B", estimated: true),
            TrackList.Entry(start: 430, end: 700, text: "C"),
        ]
        XCTAssertEqual(TrackList.movingNearestStart(to: 225, in: written)?.entries.map { $0.start }, [0, 225, 430])
        XCTAssertEqual(TrackList.movingNearestStart(to: 410, in: list)?.index, 2, "nearer to the third start")
        XCTAssertNil(TrackList.movingNearestStart(to: 1000, in: list), "far from every start")
        XCTAssertNil(TrackList.movingNearestStart(to: 3, in: list), "the first song stays at the start, and 3 s is too close to it")
        XCTAssertNil(TrackList.movingNearestStart(to: 429, in: [list[0], list[1], TrackList.Entry(start: 430, end: 433, text: "C")]), "less than 5 s from the next start")
    }

    func testSongsTheDatabaseDoesNotKnowAreNotGuessed() async {
        let names = ["Blinding Lights", "Starboy", "Nobody Has This One", "Nor This One", "Or This"]
        let result = await UntimedSongList.estimate(names: names, videoTitle: "mix", duration: 1000, source: database())
        XCTAssertNil(result.entries)
        XCTAssertTrue(result.note.hasPrefix("not split"), result.note)
    }

    func testLinesThatNameTheSingerAreUsedAsTheyAre() async {
        let source = FakeSource(records: [
            songRecord(1, "Alpha", "Singer One", 200), songRecord(2, "Beta", "Singer Two", 220), songRecord(3, "Gamma", "Singer Three", 240),
        ])
        let result = await UntimedSongList.estimate(
            names: ["Singer One - Alpha", "Singer Two - Beta", "Singer Three - Gamma"], videoTitle: "mix", duration: 660, source: source)
        XCTAssertEqual(result.entries?.map { $0.text }, ["Singer One - Alpha", "Singer Two - Beta", "Singer Three - Gamma"], result.note)
        XCTAssertEqual(result.entries?[2].start ?? 0, 420, accuracy: 0.5)
    }
}
