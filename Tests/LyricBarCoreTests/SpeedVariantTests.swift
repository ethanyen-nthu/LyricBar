// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// Line times only (made up; no real lyrics are kept here). The song is 200 s long.
private let songTimes: [Double] = [
    12.5, 20.0, 27.5, 35.0, 42.5, 50.0, 57.5, 65.0, 72.5, 80.0, 87.5, 95.0,
    102.5, 110.0, 117.5, 125.0, 132.5, 140.0, 147.5, 155.0, 162.5, 170.0, 177.5, 185.0,
]

private func lrcText(_ times: [Double]) -> String {
    times.enumerated().map { index, time in
        String(format: "[%02d:%05.2f]line %d", Int(time) / 60, time.truncatingRemainder(dividingBy: 60), index)
    }.joined(separator: "\n")
}

private func songCopy(_ id: Int, length: Double = 200, title: String = "Song", artist: String = "Artist") -> LRCLIBRecord {
    LRCLIBRecord(id: id, trackName: title, artistName: artist, albumName: nil, duration: length, plainLyrics: nil,
                 syncedLyrics: lrcText(songTimes))
}

private struct Stub: LyricsSource {
    let all: [LRCLIBRecord]
    func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { nil }
    func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] { all }
}

final class SpeedVariantTests: XCTestCase {
    // MARK: What a title says

    func testASongNamedAfterTheWordsIsNotAChangeOfSpeed() {
        for title in ["Speed Up", "加速度", "加速度 [Single Version]", "SPEED UP", "Slowed", "Accelerate"] {
            XCTAssertNil(SpeedVariant.claim(in: title), title)
        }
        XCTAssertEqual(SpeedVariant.claim(in: "Lucky Daye - Over (Speed Up)"), .faster)
        XCTAssertEqual(SpeedVariant.claim(in: "歌名 (加速)"), .faster)
        XCTAssertEqual(SpeedVariant.claim(in: "歌名 加速"), .faster)
        XCTAssertEqual(SpeedVariant.claim(in: "歌名 (降速版)"), .slower)
    }

    func testTitlesThatSayFaster() {
        for title in ["Song (Sped Up)", "Song - Sped Up Version", "Artist - Song [speed up]", "Song | Nightcore", "Song (sped-up)", "Song (1.25x)", "Song x1.5", "歌名 加速版"] {
            XCTAssertEqual(SpeedVariant.claim(in: title), .faster, title)
        }
    }

    func testTitlesThatSaySlower() {
        for title in ["Song (Slowed + Reverb)", "Song - Slowed", "Artist - Song (slowed down)", "Song (0.8x)", "Song x0.75", "歌名 慢速版", "Song [Slowed & Reverbed]"] {
            XCTAssertEqual(SpeedVariant.claim(in: title), .slower, title)
        }
    }

    func testTitlesThatSayNothingOrBoth() {
        for title in ["Song", "Song (Official Video)", "Song (Live)", "Song (Remix)", "2x Platinum", "Song (Acoustic)", "Song (Sped Up + Slowed)", "Song (1.0x)"] {
            XCTAssertNil(SpeedVariant.claim(in: title), title)
        }
    }

    // MARK: The factor

    func testTheFactorIsTheLengthOverTheRecordings() throws {
        XCTAssertEqual(try XCTUnwrap(SpeedVariant.scaleFactor(claim: .slower, videoLength: 250, studioLength: 200)), 1.25, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(SpeedVariant.scaleFactor(claim: .faster, videoLength: 160, studioLength: 200)), 0.8, accuracy: 1e-9)
    }

    func testTheFactorHasToAgreeWithTheTitle() {
        XCTAssertNil(SpeedVariant.scaleFactor(claim: .faster, videoLength: 250, studioLength: 200), "a longer version is not sped up")
        XCTAssertNil(SpeedVariant.scaleFactor(claim: .slower, videoLength: 160, studioLength: 200), "a shorter version is not slowed")
        XCTAssertNil(SpeedVariant.scaleFactor(claim: .slower, videoLength: 202, studioLength: 200), "one per cent is not a change of speed")
        XCTAssertNil(SpeedVariant.scaleFactor(claim: .slower, videoLength: 500, studioLength: 200), "two and a half times is not a speed")
        XCTAssertNil(SpeedVariant.scaleFactor(claim: .slower, videoLength: 100, studioLength: 40), "a clip has no recording to scale")
    }

    // MARK: Scaling the lines

    func testEveryTimeIsMultiplied() {
        let text = "[ar:Someone]\n[00:10.00]a\n[01:00.00]b\n[03:20.40]c"
        XCTAssertEqual(SpeedVariant.scaled(text, by: 0.8), "[ar:Someone]\n[00:08.00]a\n[00:48.00]b\n[02:40.32]c")
    }

    func testWordTagsAreMultipliedToo() {
        XCTAssertEqual(SpeedVariant.scaled("[00:10.00]<00:10.00>hi <00:10.50>there", by: 2),
                       "[00:20.00]<00:20.00>hi <00:21.00>there")
    }

    func testANonsenseFactorChangesNothing() {
        XCTAssertNil(SpeedVariant.scaled("[00:10.00]a", by: 0))
        XCTAssertNil(SpeedVariant.scaled("[00:10.00]a", by: .infinity))
    }

    // MARK: Putting it together

    func testASlowedVersionGetsTheStudioCopyMultiplied() throws {
        let copies = (1...6).map { songCopy($0) }
        let resolved = try XCTUnwrap(SpeedVariant.resolve(claim: .slower, among: copies, videoLength: 250, isSong: { _ in true }))
        XCTAssertEqual(resolved.factor, 1.25, accuracy: 1e-9)
        XCTAssertEqual(resolved.studioLength, 200)
        XCTAssertEqual(resolved.copies, 6)
        XCTAssertEqual(resolved.record.duration, 250)
        let lines = LRC.parse(resolved.record.syncedLyrics ?? "")
        XCTAssertEqual(lines.count, songTimes.count)
        XCTAssertEqual(lines.first?.time ?? 0, 12.5 * 1.25, accuracy: 0.011)
        XCTAssertEqual(lines.last?.time ?? 0, 185 * 1.25, accuracy: 0.011)
    }

    func testTheStudioLengthComesFromTheCopiesNotFromTheOnesLabelledWithTheVideo() throws {
        // Two copies carry the sped-up video's own length on lines that are timed to the studio recording.
        let copies = (1...5).map { songCopy($0) } + [songCopy(6, length: 160), songCopy(7, length: 160)]
        let resolved = try XCTUnwrap(SpeedVariant.resolve(claim: .faster, among: copies, videoLength: 160, isSong: { _ in true }))
        XCTAssertEqual(resolved.studioLength, 200)
        XCTAssertEqual(resolved.factor, 0.8, accuracy: 1e-9)
    }

    func testOtherSongsAreLeftOut() {
        let copies = (1...4).map { songCopy($0, title: "Another Song") }
        XCTAssertNil(SpeedVariant.resolve(claim: .slower, among: copies, videoLength: 250, isSong: { $0.trackName == "Song" }))
    }

    func testAClaimThatTheLengthsContradictGivesNothing() {
        let copies = (1...4).map { songCopy($0) }
        XCTAssertNil(SpeedVariant.resolve(claim: .faster, among: copies, videoLength: 250, isSong: { _ in true }))
    }

    func testLinesThatWouldRunPastTheVersionGiveNothing() {
        // The copies say 120 s but their lines run to 185 s, so they are not timed to a recording of that length.
        let copies = (1...4).map { songCopy($0, length: 120) }
        XCTAssertNil(SpeedVariant.resolve(claim: .slower, among: copies, videoLength: 150, isSong: { _ in true }),
                     "lines that end at 185 s cannot be from a 120 s recording")
    }

    // MARK: Through the lookup

    func testALookupForASpedUpTrackScalesTheStudioCopy() async throws {
        let copies = (1...6).map { songCopy($0) }
        let query = TrackQuery(title: "Song (Sped Up)", artist: "Artist", album: "", duration: 160)
        let result = try await LyricsProvider(client: Stub(all: copies)).lookup(query)
        let record = try XCTUnwrap(result.record)
        XCTAssertTrue(result.studioOnly)
        let speed = try XCTUnwrap(result.speed)
        XCTAssertEqual(speed.factor, 0.8, accuracy: 1e-9)
        XCTAssertEqual(speed.studioLength, 200)
        XCTAssertEqual(LRC.parse(record.syncedLyrics ?? "").first?.time ?? 0, 12.5 * 0.8, accuracy: 0.011)
        XCTAssertTrue(result.trace.contains { $0.contains("sped up") })
    }

    func testALookupForAnOrdinaryTrackIsNotScaled() async throws {
        let copies = (1...6).map { songCopy($0) }
        let query = TrackQuery(title: "Song", artist: "Artist", album: "", duration: 160)
        let result = try await LyricsProvider(client: Stub(all: copies)).lookup(query)
        XCTAssertNil(result.speed, "no title says the speed was changed")
    }

    func testAVideoThatSaysSlowedAndHasNoCopyOfItsLengthIsScaledNotShifted() async throws {
        let copies = (1...6).map { songCopy($0) }
        let video = YouTubeTitle.VideoText(title: "Artist - Song (Slowed + Reverb)", channel: "Artist")
        let result = try await LyricsProvider(client: Stub(all: copies)).lookupVideo(video, duration: 250)
        let record = try XCTUnwrap(result.record)
        XCTAssertTrue(result.studioOnly)
        XCTAssertEqual(try XCTUnwrap(result.speed).factor, 1.25, accuracy: 1e-9)
        XCTAssertEqual(LRC.parse(record.syncedLyrics ?? "").first?.time ?? 0, 12.5 * 1.25, accuracy: 0.011,
                       "the first line is multiplied; it is not 12.5 + 50")
    }

    func testAVideoThatSaysNothingAboutSpeedKeepsTheOldBehaviour() async throws {
        let copies = (1...6).map { songCopy($0) }
        let video = YouTubeTitle.VideoText(title: "Artist - Song (Official Video)", channel: "Artist")
        let result = try await LyricsProvider(client: Stub(all: copies)).lookupVideo(video, duration: 230)
        XCTAssertNil(result.speed)
        XCTAssertNotNil(result.record, "an official video with an intro still gets the studio recording's copy")
        XCTAssertTrue(result.studioOnly)
    }
}
