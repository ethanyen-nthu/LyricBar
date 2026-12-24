// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// Made-up lyrics: 24 lines, six seconds apart in the studio recording, the last four a chorus
/// sung twice more later.
private let studioLines: [String] = [
    "amber lanterns drift across the river",
    "quiet engines hum beneath the bridge",
    "paper cranes are folding in the wind",
    "silver clocks forget the hour again",
    "marble stairs descend into the garden",
    "velvet thunder waits behind the hills",
    "copper leaves are falling on the road",
    "distant bells are calling out my name",
    "hold the line and never let it go",
    "carry me across the burning sky",
    "winter orchards dream of summer rain",
    "crimson harbors answer to the moon",
    "we are only echoes in the dark",
    "golden shadows gather by the door",
    "restless compass points toward the sea",
    "scarlet horizons follow every step",
    "hold the line and never let it go",
    "carry me across the burning sky",
    "harbor lights are fading in the fog",
    "broken kingdoms crumble into dust",
    "hold the line and never let it go",
    "carry me across the burning sky",
    "one more night before the morning comes",
    "one more song before the world goes quiet",
]

private func stamp(_ t: Double) -> String {
    let h = Int((t * 100).rounded())
    return String(format: "%02d:%05.2f", h / 6000, Double(h % 6000) / 100)
}

/// The studio's lines timed by line only, `distance(i)` seconds later in the video.
private func lineTimed(distance: (Int) -> Double = { _ in 0 }, drop: Set<Int> = []) -> String {
    studioLines.enumerated().filter { !drop.contains($0.offset) }.map { index, text in
        "[\(stamp(20 + 6 * Double(index) + distance(index)))]\(text)"
    }.joined(separator: "\n")
}

/// The same lines with the time of every word, as the studio recording's word-timed copy has them.
private func wordTimed() -> String {
    studioLines.enumerated().map { index, text in
        let start = 20.1 + 6 * Double(index)
        let words = text.split(separator: " ")
        let tags = words.enumerated().map { k, word in
            "<\(stamp(start + 0.45 * Double(k)))>" + word + (k < words.count - 1 ? " " : "")
        }.joined()
        return "[\(stamp(start))]" + tags
    }.joined(separator: "\n")
}

private func makeRecord(_ lrc: String, id: Int, duration: Double) -> LRCLIBRecord {
    LRCLIBRecord(id: id, trackName: "Night Song", artistName: "Band", albumName: "Al", duration: duration,
                 instrumental: false, plainLyrics: nil, syncedLyrics: lrc)
}

final class WordRetimingTests: XCTestCase {
    func testAnIntroMovesEveryWordByTheSameDistance() throws {
        // The video's lines stand at 42.0 s, 48.0 s…; the studio's word-timed copy has them 0.1 s later.
        let base = makeRecord(lineTimed(distance: { _ in 22 }), id: 7, duration: 262)
        let studio = makeRecord(wordTimed(), id: -5, duration: 200)
        let moved = try XCTUnwrap(WordRetiming.retimed(base, with: studio))
        let lines = LRC.parse(try XCTUnwrap(moved.syncedLyrics))
        XCTAssertEqual(lines.count, studioLines.count)
        XCTAssertEqual(lines[0].time, 42.0, accuracy: 0.011)
        XCTAssertEqual(lines[0].words.count, 6)
        XCTAssertEqual(lines[0].words[5].time, 42.0 + 5 * 0.45, accuracy: 0.011)
        // The studio's own spacing of the words is kept; the whole line moved by one distance.
        let before = LRC.parse(studio.syncedLyrics ?? "")
        for (a, b) in zip(before, lines) {
            XCTAssertEqual(b.text, a.text)
            XCTAssertEqual(b.time - a.time, 21.9, accuracy: 0.011)
            XCTAssertEqual(a.words.map(\.text), b.words.map(\.text))
            for (x, y) in zip(a.words, b.words) { XCTAssertEqual(y.time - x.time, 21.9, accuracy: 0.011) }
        }
        XCTAssertEqual(moved.id, -5)
        XCTAssertEqual(moved.duration, 262, "takes the length of the video")
    }

    func testACutInTheMiddleGivesEachPartItsOwnDistance() throws {
        // Lines 0–13 are 22 s later in the video; a stretch is added, and lines 14 on are 24.6 s later.
        let base = makeRecord(lineTimed(distance: { $0 < 14 ? 22 : 24.6 }), id: 7, duration: 270)
        let moved = try XCTUnwrap(WordRetiming.retimed(base, with: makeRecord(wordTimed(), id: -5, duration: 200)))
        let lines = LRC.parse(try XCTUnwrap(moved.syncedLyrics))
        XCTAssertEqual(lines[3].time, 20 + 18 + 22, accuracy: 0.011)
        XCTAssertEqual(lines[13].time, 20 + 78 + 22, accuracy: 0.011)
        XCTAssertEqual(lines[14].time, 20 + 84 + 24.6, accuracy: 0.011)
        XCTAssertEqual(lines[23].time, 20 + 138 + 24.6, accuracy: 0.011)
    }

    func testALineSungAgainIsPlacedByTheLinesAroundIt() throws {
        // "hold the line…" is sung three times; the copy before the cut and the copy after it get different distances.
        let base = makeRecord(lineTimed(distance: { $0 < 16 ? 10 : 12.5 }), id: 7, duration: 230)
        let moved = try XCTUnwrap(WordRetiming.retimed(base, with: makeRecord(wordTimed(), id: -5, duration: 200)))
        let lines = LRC.parse(try XCTUnwrap(moved.syncedLyrics))
        XCTAssertEqual(lines[8].time, 20 + 48 + 10, accuracy: 0.011)
        XCTAssertEqual(lines[16].time, 20 + 96 + 12.5, accuracy: 0.011)
        XCTAssertEqual(lines[20].time, 20 + 120 + 12.5, accuracy: 0.011)
    }

    func testAFewMissingLinesDoNotStopIt() throws {
        let base = makeRecord(lineTimed(distance: { _ in 22 }, drop: [2, 9, 17]), id: 7, duration: 262)
        let moved = try XCTUnwrap(WordRetiming.retimed(base, with: makeRecord(wordTimed(), id: -5, duration: 200)))
        let lines = LRC.parse(try XCTUnwrap(moved.syncedLyrics))
        // A line the base lacks still moves with the lines around it.
        XCTAssertEqual(lines[9].time, 20 + 54 + 22, accuracy: 0.011)
    }

    func testTimesThatAreOffByAFractionStillAgree() throws {
        // Two people timing the same video differ by a few tenths; the middle of them is used.
        let wobble: [Double] = [0.2, -0.3, 0.1, 0.4, -0.2, 0.0, 0.3, -0.4, 0.1, -0.1, 0.25, -0.25]
        let base = makeRecord(lineTimed(distance: { 22 + wobble[$0 % wobble.count] }), id: 7, duration: 262)
        let moved = try XCTUnwrap(WordRetiming.retimed(base, with: makeRecord(wordTimed(), id: -5, duration: 200)))
        let lines = LRC.parse(try XCTUnwrap(moved.syncedLyrics))
        XCTAssertEqual(lines[0].time, 42.0, accuracy: 0.15)
    }

    func testLyricsThatAreNotTheSameAreNotMoved() {
        let other = (0..<20).map { "[\(stamp(20 + 6 * Double($0) + 22))]totally different words number \($0 * 7 + 1) here" }.joined(separator: "\n")
        XCTAssertNil(WordRetiming.retimed(makeRecord(other, id: 7, duration: 262), with: makeRecord(wordTimed(), id: -5, duration: 200)))
    }

    func testLinesThatAreNotAtASteadyDistanceAreNotMoved() {
        // A live version or a remix: the same words, but each line lands somewhere else.
        let scatter: [Double] = [3, -4, 9, -2, 14, 1, -8, 6, 11, -5, 2, 17, -9, 4, 8, -3, 12, 0, 7, -6, 15, 5, -1, 10]
        let base = makeRecord(lineTimed(distance: { 22 + scatter[$0] }), id: 7, duration: 262)
        XCTAssertNil(WordRetiming.retimed(base, with: makeRecord(wordTimed(), id: -5, duration: 200)))
    }

    func testACopyThatCoversOnlyAPartOfTheSongIsNotMoved() {
        // Only the first six lines are in the base (a short clip); too little to say where the rest goes.
        let part = lineTimed(distance: { _ in 22 }).components(separatedBy: "\n").prefix(6).joined(separator: "\n")
        XCTAssertNil(WordRetiming.retimed(makeRecord(part, id: 7, duration: 60), with: makeRecord(wordTimed(), id: -5, duration: 200)))
    }

    func testACopyWithoutWordTimingIsNotUsed() {
        XCTAssertNil(WordRetiming.retimed(makeRecord(lineTimed(), id: 7, duration: 200), with: makeRecord(lineTimed(distance: { _ in 5 }), id: 8, duration: 200)))
    }

    func testAMoveThatWouldStartBeforeTheBeginningIsRefused() {
        // The video has no first six lines (cut), and its rest stands 25 s before the studio's: the studio's
        // first line would have to start before the video does.
        let base = makeRecord(lineTimed(distance: { _ in -25 }, drop: Set(0..<6)), id: 7, duration: 200)
        XCTAssertNil(WordRetiming.retimed(base, with: makeRecord(wordTimed(), id: -5, duration: 220)))
    }

    func testBaseLinesThatHoldTwoStudioLinesEachStillGiveOneDistance() throws {
        // Many copies join the studio's short lines in twos. The second line of each pair then starts later
        // than the joined line does, so it must not vote for a distance 6 s off (it used to: the first and
        // second lines of the song came out 3 s early and some lines out of order).
        let joined = stride(from: 0, to: studioLines.count, by: 2).map { i in
            "[\(stamp(20 + 6 * Double(i) + 3))]\(studioLines[i]) \(studioLines[i + 1])"
        }.joined(separator: "\n")
        let base = makeRecord(joined, id: 7, duration: 262)
        let studio = makeRecord(wordTimed(), id: -5, duration: 200)
        let moved = try XCTUnwrap(WordRetiming.retimed(base, with: studio))
        let lines = LRC.parse(try XCTUnwrap(moved.syncedLyrics))
        let before = LRC.parse(studio.syncedLyrics ?? "")
        XCTAssertEqual(lines.count, before.count)
        for (a, b) in zip(before, lines) {
            // The word-timed copy stands 0.1 s after the lines, and the video 3 s before that.
            XCTAssertEqual(b.time - a.time, 2.9, accuracy: 0.011, a.text)
        }
        for pair in zip(lines, lines.dropFirst()) { XCTAssertLessThanOrEqual(pair.0.time, pair.1.time) }
    }

    func testALineBeforeACutDoesNotDragTheOneAfterItAlong() throws {
        // Lines joined in twos, with a cut between pairs: the pair after the cut has its own distance.
        let joined = stride(from: 0, to: studioLines.count, by: 2).map { i in
            "[\(stamp(20 + 6 * Double(i) + (i < 12 ? 3 : 5.5)))]\(studioLines[i]) \(studioLines[i + 1])"
        }.joined(separator: "\n")
        let moved = try XCTUnwrap(WordRetiming.retimed(makeRecord(joined, id: 7, duration: 270), with: makeRecord(wordTimed(), id: -5, duration: 200)))
        let lines = LRC.parse(try XCTUnwrap(moved.syncedLyrics))
        XCTAssertEqual(lines[11].time, 20 + 66 + 3, accuracy: 0.011)
        XCTAssertEqual(lines[12].time, 20 + 72 + 5.5, accuracy: 0.011)
        XCTAssertEqual(lines[13].time, 20 + 78 + 5.5, accuracy: 0.011)
    }

    func testALineInTheMiddleOfAnotherSaysNothingAboutWhereItStarts() {
        XCTAssertTrue(WordRetiming.same("holdtheline", "holdthelineandnever"))
        XCTAssertTrue(WordRetiming.same("holdthelineandnever", "holdtheline"))
        XCTAssertFalse(WordRetiming.same("andneverletitgo", "holdthelineandneverletitgo"))
        XCTAssertFalse(WordRetiming.same("hold", "holdtheline"))
    }

    func testAnEarlierVideoIsMovedBackwards() throws {
        let base = makeRecord(lineTimed(distance: { _ in -12 }), id: 7, duration: 190)
        let moved = try XCTUnwrap(WordRetiming.retimed(base, with: makeRecord(wordTimed(), id: -5, duration: 202)))
        XCTAssertEqual(LRC.parse(try XCTUnwrap(moved.syncedLyrics))[0].time, 8.0, accuracy: 0.011)
    }

    func testTheUpgradeFunctionMovesOnlyWhenAllowed() throws {
        let base = makeRecord(lineTimed(distance: { _ in 22 }), id: 7, duration: 262)
        let studio = makeRecord(wordTimed(), id: -5, duration: 200)
        XCTAssertNil(WordTimingUpgrade.upgraded(base, with: studio))
        XCTAssertNil(WordTimingUpgrade.upgraded(base, with: studio, allowShift: false))
        XCTAssertNotNil(WordTimingUpgrade.upgraded(base, with: studio, allowShift: true))
        // Copies already in step need no move.
        let inStep = makeRecord(lineTimed(), id: 7, duration: 200)
        XCTAssertEqual(WordTimingUpgrade.upgraded(inStep, with: studio, allowShift: true)?.id, -5)
    }

    func testShiftedTimesAreWrittenBackAsTheyAreRead() {
        XCTAssertEqual(WordRetiming.shifted("[01:05.50]<01:05.50>a <01:06.00>b", by: 22.17), "[01:27.67]<01:27.67>a <01:28.17>b")
        XCTAssertEqual(WordRetiming.shifted("[00:10.00]plain", by: -4), "[00:06.00]plain")
        XCTAssertNil(WordRetiming.shifted("[00:03.00]plain", by: -4))
        XCTAssertEqual(WordRetiming.shifted("[00:03.00]<00:03.00>1:30 <00:03.40>pm", by: 60), "[01:03.00]<01:03.00>1:30 <01:03.40>pm")
    }

    // MARK: Lengths

    func testTheStudioLengthIsTheOneMostCopiesHave() {
        func timed(_ id: Int, _ d: Double) -> LRCLIBRecord { makeRecord(lineTimed(), id: id, duration: d) }
        let copies = [timed(1, 262), timed(2, 200), timed(3, 200.4), timed(4, 199.6), timed(5, 254), timed(6, 263)]
        XCTAssertEqual(WordRetiming.studioLengths(in: copies, besides: 262), [200, 254])
    }

    func testLengthsOfCopiesWithoutTimingOrFarOffAreLeftOut() {
        let plain = LRCLIBRecord(id: 9, trackName: "x", artistName: "y", albumName: nil, duration: 200, instrumental: false, plainLyrics: "words", syncedLyrics: nil)
        let hour = makeRecord(lineTimed(), id: 10, duration: 3600)
        XCTAssertEqual(WordRetiming.studioLengths(in: [plain, hour], besides: 262), [])
        XCTAssertEqual(WordRetiming.studioLengths(in: [makeRecord(lineTimed(), id: 11, duration: 262)], besides: 262), [])
    }
}

private struct VideoCopies: LyricsSource {
    let all: [LRCLIBRecord]
    func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { nil }
    func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] { all }
}

/// Like Kugou and Better Lyrics: only a copy whose length is near the length asked about.
private struct StudioWordSource: FallbackLyricsSource {
    let name = "Studio"
    var givesWordTiming: Bool { true }
    let record: LRCLIBRecord
    func find(_ query: TrackQuery) async -> LRCLIBRecord? {
        guard let length = record.duration, query.duration > 0, abs(length - query.duration) <= 3 else { return nil }
        return record
    }
}

final class VideoWordTimingLookupTests: XCTestCase {
    private let video = TrackQuery(title: "Night Song", artist: "Band", album: "", duration: 262)

    private func provider() -> LyricsProvider {
        LyricsProvider(client: VideoCopies(all: [
            makeRecord(lineTimed(distance: { _ in 22 }), id: 1, duration: 262),
            makeRecord(lineTimed(), id: 2, duration: 200),
            makeRecord(lineTimed(distance: { _ in 0.2 }), id: 3, duration: 200.5),
        ]))
    }

    func testAVideoGetsTheStudioRecordingsWordsMovedOntoIt() async throws {
        let studio = StudioWordSource(record: makeRecord(wordTimed(), id: -5, duration: 200))
        let result = try await provider().lookup(video, words: studio, isVideo: true)
        let found = try XCTUnwrap(result.record)
        XCTAssertTrue(WordTimingUpgrade.hasWords(found), result.trace.joined(separator: "\n"))
        XCTAssertEqual(LRC.parse(try XCTUnwrap(found.syncedLyrics))[0].time, 42.0, accuracy: 0.011)
        XCTAssertEqual(found.duration, 262)
        XCTAssertTrue(result.trace.contains { $0.contains("Studio: word-timed lyrics for the 200 s recording") }, result.trace.joined(separator: "\n"))
        XCTAssertEqual(result.timingBase?.id, 1, "the studio recording is judged from the copy that was replaced")
    }

    func testALongerCutOfASongGetsTheUsualOnesWordsOnItsOwnLines() async throws {
        let studio = StudioWordSource(record: makeRecord(wordTimed(), id: -5, duration: 200))
        let result = try await provider().lookup(video, words: studio, isVideo: false)
        let found = try XCTUnwrap(result.record)
        XCTAssertTrue(WordTimingUpgrade.hasWords(found))
        XCTAssertEqual(LRC.parse(try XCTUnwrap(found.syncedLyrics))[0].time, 42.0, accuracy: 0.011)
    }

    func testASongWhoseWordTimedCopyIsCutAnotherWayGetsItsWordsMovedOntoTheLines() async throws {
        // Not a video: the length is the song's own. The word-timed copy stands three seconds from the line-timed
        // one, as Kugou's and LRCLIB's copies often do, so it is moved onto the lines instead of being left out.
        let song = TrackQuery(title: "Night Song", artist: "Band", album: "", duration: 200)
        let lines = LyricsProvider(client: VideoCopies(all: [makeRecord(lineTimed(distance: { _ in 3 }), id: 1, duration: 200)]))
        let studio = StudioWordSource(record: makeRecord(wordTimed(), id: -5, duration: 200))
        let result = try await lines.lookup(song, words: studio, isVideo: false)
        let found = try XCTUnwrap(result.record)
        XCTAssertTrue(WordTimingUpgrade.hasWords(found), result.trace.joined(separator: "\n"))
        XCTAssertEqual(LRC.parse(try XCTUnwrap(found.syncedLyrics))[0].time, 23.0, accuracy: 0.011)
    }

    func testASongWhoseWordTimedCopyStandsOnTheLinesIsStillUsedAsItIs() async throws {
        let song = TrackQuery(title: "Night Song", artist: "Band", album: "", duration: 200)
        let lines = LyricsProvider(client: VideoCopies(all: [makeRecord(lineTimed(distance: { _ in 0.2 }), id: 1, duration: 200)]))
        let studio = StudioWordSource(record: makeRecord(wordTimed(), id: -5, duration: 200))
        let result = try await lines.lookup(song, words: studio, isVideo: false)
        XCTAssertEqual(result.record?.id, -5)
        XCTAssertEqual(LRC.parse(try XCTUnwrap(result.record?.syncedLyrics))[0].time, 20.1, accuracy: 0.011)
    }

    func testTheStudioCopyIsStillPutOnTheLinesWhenItDoesNotLineUp() async throws {
        // The studio copy is timed another way: its lines do not stand at one distance from the video's. Its words
        // are not dropped: each line keeps the video's start and takes the studio's pauses between words.
        let scatter: [Double] = [2.5, -2, 1, -2.5, 2, 0, -1.5, 2.5, -1, 1.5, -2.5, 2, -0.5, 1, -2, 2.5, 0.5, -2.5, 1.5, -1, 2, -2, 0, 2.5]
        let odd = LyricsProvider(client: VideoCopies(all: [
            makeRecord(lineTimed(distance: { 22 + scatter[$0] }), id: 1, duration: 262),
            makeRecord(lineTimed(), id: 2, duration: 200),
        ]))
        let studio = StudioWordSource(record: makeRecord(wordTimed(), id: -5, duration: 200))
        let result = try await odd.lookup(video, words: studio, isVideo: true)
        let found = try XCTUnwrap(result.record)
        XCTAssertTrue(WordTimingUpgrade.hasWords(found), result.trace.joined(separator: "\n"))
        XCTAssertEqual(LRC.parse(try XCTUnwrap(found.syncedLyrics)).count, studioLines.count)
    }

    func testTheVideosOwnCaptionsCanBeTheBase() async {
        let captions = makeRecord(lineTimed(distance: { _ in 22.3 }), id: 0, duration: 262)
        let studio = StudioWordSource(record: makeRecord(wordTimed(), id: -5, duration: 200))
        let moved = await provider().shiftedWordCopy(for: captions, query: video, sources: [studio], alsoAsPlaying: true)
        XCTAssertNotNil(moved.record, moved.trace.joined(separator: "\n"))
        XCTAssertEqual(LRC.parse(moved.record?.syncedLyrics ?? "").first?.time ?? 0, 42.3, accuracy: 0.011)
    }

    func testWithoutAnyOtherLengthThereIsNothingToAskFor() async {
        let only = LyricsProvider(client: VideoCopies(all: [makeRecord(lineTimed(), id: 1, duration: 262)]))
        let studio = StudioWordSource(record: makeRecord(wordTimed(), id: -5, duration: 200))
        let moved = await only.shiftedWordCopy(for: makeRecord(lineTimed(), id: 0, duration: 262), query: video, sources: [studio])
        XCTAssertNil(moved.record)
    }

    func testASourceThatKnowsTheSongByItsOwnNameIsAskedByThatName() async {
        // The video's title gives no usable name, but the lyrics copy has the song's: the word-timed source holds the song under that.
        let source = NamedWordSource(name: "Night Song", record: makeRecord(wordTimed(), id: -5, duration: 200))
        let junk = TrackQuery(title: "Only the original singer can top the original!", artist: "Some Channel", album: "", duration: 262)
        let moved = await provider().shiftedWordCopy(for: makeRecord(lineTimed(distance: { _ in 22 }), id: 1, duration: 262), query: junk,
                                                     sources: [source], alsoAsPlaying: true)
        XCTAssertNotNil(moved.record, moved.trace.joined(separator: "\n"))
        XCTAssertNil(LyricsProvider.queryNamedBy(makeRecord(lineTimed(), id: 3, duration: 200), like: video), "the query already says it")
    }
}

/// Lines that stand at no steady distance from the studio's: each a different number of seconds later.
private func wobble(_ i: Int) -> Double { [2.0, 3.5, 1.5, 4.0, 2.5, 3.0][i % 6] }

final class LineByLineWordTests: XCTestCase {
    func testEachLineKeepsItsOwnStartAndTheStudiosPausesBetweenWords() throws {
        let base = makeRecord(lineTimed(distance: wobble), id: 7, duration: 262)
        let studio = makeRecord(wordTimed(), id: -5, duration: 200)
        let record = try XCTUnwrap(WordRetiming.followed(base, with: studio))
        let lines = LRC.parse(try XCTUnwrap(record.syncedLyrics))
        XCTAssertEqual(lines.count, studioLines.count)
        for (i, line) in lines.enumerated() {
            XCTAssertEqual(line.time, 20 + 6 * Double(i) + wobble(i), accuracy: 0.011, "line \(i) starts where the base says")
            XCTAssertEqual(line.words.count, studioLines[i].split(separator: " ").count)
            XCTAssertEqual(line.words[1].time, line.time + 0.45, accuracy: 0.011, "the pause after the first word is the studio's")
        }
    }

    func testTheCopyIsNotDroppedWhenTheDistanceIsNotSteady() throws {
        let base = makeRecord(lineTimed(distance: wobble), id: 7, duration: 262)
        let studio = makeRecord(wordTimed(), id: -5, duration: 200)
        let upgraded = try XCTUnwrap(WordTimingUpgrade.upgraded(base, with: studio, allowShift: true))
        XCTAssertTrue(WordTimingUpgrade.hasWords(upgraded))
        XCTAssertEqual(upgraded.id, -5)
    }

    func testAPaceDifferenceStretchesThePauses() throws {
        // The base runs a quarter slower: lines 7.5 s apart where the studio has them 6 s apart.
        let base = makeRecord(lineTimed(distance: { 1.5 * Double($0) }), id: 7, duration: 250)
        let studio = makeRecord(wordTimed(), id: -5, duration: 200)
        let lines = LRC.parse(try XCTUnwrap(WordRetiming.followed(base, with: studio)?.syncedLyrics))
        XCTAssertEqual(lines[10].words[1].time, lines[10].time + 0.45 * 1.25, accuracy: 0.02)
    }

    func testNoWordPassesTheStartOfTheNextLine() throws {
        // Lines only one second apart: the studio's pauses cannot fit, so the words are held to the line.
        let base = makeRecord(lineTimed(distance: { -5 * Double($0) }), id: 7, duration: 100)
        let studio = makeRecord(wordTimed(), id: -5, duration: 200)
        let lines = LRC.parse(try XCTUnwrap(WordRetiming.followed(base, with: studio)?.syncedLyrics))
        for (index, line) in lines.enumerated().dropLast() {
            XCTAssertTrue(line.words.allSatisfy { $0.time <= lines[index + 1].time }, "line \(index)")
        }
    }

    func testALineTheStudioSplitsInTwoIsJoined() throws {
        var rows = wordTimed().components(separatedBy: "\n")
        rows[0] = "[00:20.10]<00:20.10>amber <00:20.55>lanterns <00:21.00>drift\n[00:21.45]<00:21.45>across <00:21.90>the <00:22.35>river"
        let base = makeRecord(lineTimed(distance: wobble), id: 7, duration: 262)
        let studio = makeRecord(rows.joined(separator: "\n"), id: -5, duration: 200)
        let lines = LRC.parse(try XCTUnwrap(WordRetiming.followed(base, with: studio)?.syncedLyrics))
        XCTAssertEqual(lines.count, studioLines.count)
        XCTAssertEqual(lines[0].words.count, 6)
        XCTAssertEqual(lines[0].text, studioLines[0])
        XCTAssertEqual(lines[0].words[3].time, lines[0].time + 1.35, accuracy: 0.011)
    }

    func testALineTheStudioLacksStaysWithoutWords() throws {
        let base = makeRecord("[00:05.00]ooh\n" + lineTimed(distance: wobble), id: 7, duration: 262)
        let studio = makeRecord(wordTimed(), id: -5, duration: 200)
        let lines = LRC.parse(try XCTUnwrap(WordRetiming.followed(base, with: studio)?.syncedLyrics))
        XCTAssertEqual(lines.count, studioLines.count + 1)
        XCTAssertEqual(lines[0].text, "ooh")
        XCTAssertTrue(lines[0].words.isEmpty)
        XCTAssertEqual(lines[1].words.count, 6)
    }

    func testAFewSlightlyDifferentWordsStillMatch() throws {
        var rows = wordTimed().components(separatedBy: "\n")
        rows[3] = rows[3].replacingOccurrences(of: "forget", with: "forgets")
        let base = makeRecord(lineTimed(distance: wobble), id: 7, duration: 262)
        let studio = makeRecord(rows.joined(separator: "\n"), id: -5, duration: 200)
        let lines = LRC.parse(try XCTUnwrap(WordRetiming.followed(base, with: studio)?.syncedLyrics))
        XCTAssertEqual(lines[3].words.count, 6)
    }

    func testOtherLyricsAreLeftAlone() {
        let other = studioLines.enumerated().map { "[\(stamp(20 + 6 * Double($0.offset)))]" + String($0.element.reversed()) }.joined(separator: "\n")
        let studio = makeRecord(wordTimed(), id: -5, duration: 200)
        XCTAssertNil(WordRetiming.followed(makeRecord(other, id: 7, duration: 262), with: studio))
    }

    func testACopyWithoutWordsIsNothingToPutOnTheLines() {
        let base = makeRecord(lineTimed(distance: wobble), id: 7, duration: 262)
        XCTAssertNil(WordRetiming.followed(base, with: makeRecord(lineTimed(), id: -5, duration: 200)))
    }

    func testHowAlikeTwoLinesAre() {
        XCTAssertEqual(WordRetiming.similarity("night", "night"), 1)
        XCTAssertGreaterThan(WordRetiming.similarity("silverclocksforgetthehouragain", "silverclocksforgetsthehouragain"), 0.9)
        XCTAssertLessThan(WordRetiming.similarity("amberlanternsdrift", "marblestairsdescend"), 0.4)
        XCTAssertEqual(WordRetiming.similarity("ab", "abc"), 0)
    }
}

/// Like `StudioWordSource`, but it only knows the song by one name.
private struct NamedWordSource: FallbackLyricsSource {
    let name: String
    let record: LRCLIBRecord
    var givesWordTiming: Bool { true }
    func find(_ query: TrackQuery) async -> LRCLIBRecord? {
        guard query.title == name, let length = record.duration, query.duration > 0, abs(length - query.duration) <= 3 else { return nil }
        return record
    }
}
