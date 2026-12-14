// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class BetterLyricsTests: XCTestCase {
    /// The shape Better Lyrics sends for a word-timed song: lines as <p>, words as <span>, a
    /// word cut in two syllables, a backing vocal inside its own span, and the song's length.
    private let sample = """
    <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" itunes:timing="Word"><head></head>\
    <body dur="3:21.570"><div begin="27.395" end="48.621" itunes:songPart="Verse">\
    <p begin="27.395" end="28.960" itunes:key="L1"><span begin="27.395" end="27.549">I</span> <span begin="27.549" end="27.740">been</span> <span begin="27.740" end="28.077">tryna</span> <span begin="28.077" end="28.960">call</span></p>\
    <p begin="30.189" end="32.529" itunes:key="L2"><span begin="30.189" end="30.396">I&apos;ve</span> <span begin="30.396" end="30.642">been</span> <span begin="30.642" end="31.839">on my</span> <span begin="31.839" end="31.996">e</span><span begin="31.996" end="32.529">nough</span></p>\
    <p begin="1:03.250" end="1:05.000" itunes:key="L3"><span begin="1:03.250" end="1:04.000">Oh</span> <span ttm:role="x-bg"><span begin="1:04.000" end="1:05.000">(ooh)</span></span></p>\
    </div></body></tt>
    """

    func testReadsEveryWordAndSyllableWithItsOwnTime() throws {
        let result = try XCTUnwrap(TTML.enhancedLRC(from: sample))
        XCTAssertEqual(result.duration ?? 0, 201.57, accuracy: 0.001)
        let lines = result.lrc.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], "[00:27.39]<00:27.39>I <00:27.54>been <00:27.74>tryna <00:28.07>call")
        // Entities are read, and the two syllables of one word stay one word on screen.
        XCTAssertEqual(lines[1], "[00:30.18]<00:30.18>I've <00:30.39>been <00:30.64>on my <00:31.83>e<00:31.99>nough")
        XCTAssertEqual(lines[2], "[01:03.25]<01:03.25>Oh <01:04.00>(ooh)")
    }

    func testTheOutputIsReadBackAsWordTimedLyrics() throws {
        let result = try XCTUnwrap(TTML.enhancedLRC(from: sample))
        let parsed = LRC.parse(result.lrc)
        XCTAssertEqual(parsed.map(\.text), ["I been tryna call", "I've been on my enough", "Oh (ooh)"])
        XCTAssertEqual(parsed[0].words.count, 4)
        XCTAssertEqual(parsed[0].words[1].time, 27.54, accuracy: 0.01)
        let record = LRCLIBRecord(id: -1, trackName: nil, artistName: nil, albumName: nil, duration: nil, instrumental: false, plainLyrics: nil, syncedLyrics: result.lrc)
        XCTAssertTrue(WordTimingUpgrade.hasWords(record))
    }

    func testTimesInEveryWrittenForm() {
        XCTAssertEqual(TTML.seconds("27.395"), 27.395)
        XCTAssertEqual(TTML.seconds("1:03.250"), 63.25)
        XCTAssertEqual(TTML.seconds("1:02:03.5"), 3723.5)
        XCTAssertEqual(TTML.seconds("12.5s"), 12.5)
        XCTAssertNil(TTML.seconds("soon"))
        XCTAssertNil(TTML.seconds(""))
    }

    func testAFileThatIsNotLyricsGivesNothing() {
        XCTAssertNil(TTML.enhancedLRC(from: ""))
        XCTAssertNil(TTML.enhancedLRC(from: "<html><body>Not found</body></html>"))
        // Two lines are not enough to be a song.
        XCTAssertNil(TTML.enhancedLRC(from: "<body><p begin=\"1.0\"><span begin=\"1.0\">a</span></p><p begin=\"2.0\"><span begin=\"2.0\">b</span></p></body>"))
    }

    func testALineWithoutWordTimesStillKeepsItsText() throws {
        let line = { (t: Int, w: String) in "<p begin=\"\(t).0\" end=\"\(t + 1).0\">\(w)</p>" }
        let ttml = "<body>" + line(1, "one") + line(3, "two") + line(5, "three") + "</body>"
        let result = try XCTUnwrap(TTML.enhancedLRC(from: ttml))
        XCTAssertEqual(result.lrc, "[00:01.00]one\n[00:03.00]two\n[00:05.00]three")
    }

    // MARK: The source

    private func json(_ ttml: String) -> Data {
        try! JSONSerialization.data(withJSONObject: ["ttml": ttml])
    }

    func testAnAnswerBecomesAWordTimedRecord() async throws {
        let data = json(sample)
        let source = BetterLyricsSource(fetch: { request in
            let url = request.url!.absoluteString
            XCTAssertTrue(url.hasPrefix("https://api.betterlyrics.org/getLyrics?"), url)
            XCTAssertTrue(url.contains("s=Blinding%20Lights") || url.contains("s=Blinding+Lights"), url)
            XCTAssertTrue(url.contains("d=202"), url)
            return data
        })
        let found = await source.find(TrackQuery(title: "Blinding Lights", artist: "The Weeknd", album: "After Hours", duration: 201.6))
        let record = try XCTUnwrap(found)
        XCTAssertTrue(record.hasSynced)
        XCTAssertTrue(WordTimingUpgrade.hasWords(record))
        XCTAssertEqual(LyricSourceName.name(forRecordID: record.id), "Better Lyrics")
        XCTAssertLessThan(record.id, LyricSourceName.betterLyricsBase / 2)
        XCTAssertEqual(record.duration ?? 0, 201.57, accuracy: 0.01)
    }

    func testAnotherRecordingOfAnotherLengthIsNotUsed() async {
        let data = json(sample)
        let source = BetterLyricsSource(fetch: { _ in data })
        // The copy runs 3:21; a 6-minute live cut is not it.
        let found = await source.find(TrackQuery(title: "Blinding Lights", artist: "The Weeknd", album: "", duration: 360))
        XCTAssertNil(found)
    }

    func testARefusalOrNonsenseGivesNothing() async {
        let refused = BetterLyricsSource(fetch: { _ in throw LyricsError.invalidResponse })
        let none = await refused.find(TrackQuery(title: "Anything", artist: "Anyone", album: "", duration: 200))
        XCTAssertNil(none)
        let junk = BetterLyricsSource(fetch: { _ in Data("{\"error\":\"nope\"}".utf8) })
        let nothing = await junk.find(TrackQuery(title: "Anything", artist: "Anyone", album: "", duration: 200))
        XCTAssertNil(nothing)
        let noLength = await BetterLyricsSource(fetch: { _ in Data() }).find(TrackQuery(title: "x", artist: "y", album: "", duration: 0))
        XCTAssertNil(noLength)
    }

    func testTheSameSongGetsTheSameNumberAndKugouStaysKugou() {
        let q = TrackQuery(title: "Song", artist: "Artist", album: "", duration: 100)
        XCTAssertEqual(BetterLyricsSource.number(for: q), BetterLyricsSource.number(for: q))
        XCTAssertEqual(LyricSourceName.name(forRecordID: LyricSourceName.kugouBase - 12345), "Kugou")
        XCTAssertEqual(LyricSourceName.name(forRecordID: -2222), "NetEase")
        XCTAssertEqual(LyricSourceName.name(forRecordID: 77), "LRCLIB #77")
    }
}
