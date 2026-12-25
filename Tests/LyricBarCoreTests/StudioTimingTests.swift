// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// Line times only (made up; no real lyrics are kept here).
private let studioTimes: [Double] = [
    23.5, 35.4, 41.6, 52.5, 59.9, 70.7, 80.1, 87.4, 94.5, 105.1, 112.8, 125.0, 137.2,
    143.4, 154.3, 165.9, 172.4, 182.0, 189.2, 196.5, 206.9, 211.9, 218.1, 225.4, 236.1, 240.5,
]

private func lrc(_ times: [Double]) -> String {
    times.enumerated().map { index, time in
        String(format: "[%02d:%05.2f]line %d", Int(time) / 60, time.truncatingRemainder(dividingBy: 60), index)
    }.joined(separator: "\n")
}

private func studioCopy(_ id: Int, name: String = "退後", artist: String = "Jay Chou", length: Double, shift: Double = 0, times: [Double] = studioTimes) -> LRCLIBRecord {
    LRCLIBRecord(id: id, trackName: name, artistName: artist, albumName: nil, duration: length, plainLyrics: nil,
                 syncedLyrics: lrc(times.map { $0 + shift }))
}

private struct Copies: LyricsSource {
    let all: [LRCLIBRecord]
    func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { nil }
    func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] { all }
}

final class StudioTimingTests: XCTestCase {
    private let mv = YouTubeTitle.VideoText(title: "周杰倫 Jay Chou【退後 A Step Back】-Official Music Video", channel: "周杰倫 Jay Chou")

    // MARK: Which copies can be the song in a video of another length

    func testAMusicVideoLongerThanTheRecordingStillFitsAsTheStudioRecording() {
        let record = studioCopy(1, length: 261)
        XCTAssertNil(YouTubeTitle.score(record, for: mv, duration: 303), "no copy is timed to a recording this long")
        XCTAssertNotNil(YouTubeTitle.studioFit(record, for: mv, duration: 303))
    }

    func testACutVideoStillFitsButAFragmentDoesNot() {
        XCTAssertNotNil(YouTubeTitle.studioFit(studioCopy(1, length: 320), for: mv, duration: 270), "a cut of the video is the same song")
        XCTAssertNil(YouTubeTitle.studioFit(studioCopy(1, length: 320), for: mv, duration: 150), "less than half is a clip, not the song")
        XCTAssertNil(YouTubeTitle.studioFit(studioCopy(1, length: 320), for: mv, duration: 318), "within a few seconds is the ordinary lookup's job")
    }

    func testAnotherArtistsSongOfTheSameNameDoesNotFitAnOrdinaryVideo() {
        let other = studioCopy(2, artist: "Someone Else", length: 261)
        let video = YouTubeTitle.VideoText(title: "Nobody - 退後 (Official Music Video)", channel: "Nobody")
        XCTAssertNil(YouTubeTitle.studioFit(other, for: video, duration: 303))
    }

    func testAnAbsurdlyLongerVideoDoesNotFit() {
        XCTAssertNil(YouTubeTitle.studioFit(studioCopy(1, length: 100), for: mv, duration: 303), "a 200 s difference is not an intro")
    }

    func testALiveClipOfACoverFitsByItsLongNameWhateverItsArtist() {
        let live = YouTubeTitle.VideoText(
            title: "蔡依林 Jolin Tsai X 田馥甄 Hebe《刻在我心底的名字 Your Name Engraved Herein》Official Live Music Video",
            channel: "JOLIN 蔡依林")
        let original = studioCopy(3, name: "刻在我心底的名字", artist: "盧廣仲", length: 320)
        XCTAssertNil(YouTubeTitle.score(original, for: live, duration: 312))
        XCTAssertNotNil(YouTubeTitle.studioFit(original, for: live, duration: 312))
        let shortName = studioCopy(4, name: "退後", artist: "Jay Chou", length: 261)
        let liveShort = YouTubeTitle.VideoText(title: "Someone Else 退後 (Live)", channel: "Someone Else")
        XCTAssertNil(YouTubeTitle.studioFit(shortName, for: liveShort, duration: 250), "a two-character name says too little without the artist")
    }

    func testACopyTurnedDownForItsLengthIsStillTheStudioRecording() async throws {
        let video = YouTubeTitle.VideoText(title: "Some Singer - Paper Boats (feat. Somebody Else) (Official Music Video)", channel: "Some Singer")
        let known = studioCopy(7, name: "Paper Boats (feat. Somebody Else)", artist: "Some Singer", length: 267)
        let nothing = LyricsProvider(client: Copies(all: []))
        let found = try await nothing.lookupVideo(video, duration: 281, seen: [known])
        XCTAssertEqual(found.record?.id, 7)
        XCTAssertTrue(found.studioOnly)
        XCTAssertFalse(YouTubeTitle.searchTexts(video).contains { $0.lowercased().contains("feat") || $0.contains("Somebody") })
    }

    func testASongIsAskedForByItsOwnLengthWhenTheVideoIsLonger() async throws {
        let json = Data(#"{"results":[{"trackName":"Paper Boats (Live)","artistName":"Other People","trackTimeMillis":230000},{"trackName":"Paper Boats","artistName":"Some Singer","trackTimeMillis":230000}]}"#.utf8)
        let query = TrackQuery(title: "Paper Boats", artist: "Some Singer", album: "", duration: 262)
        XCTAssertEqual(AppleSongNames.studioLength(from: json, for: query), 230)
        var other = query
        other.artist = "Nobody"
        XCTAssertNil(AppleSongNames.studioLength(from: json, for: other))
        var short = query
        short.duration = 231
        XCTAssertNil(AppleSongNames.studioLength(from: json, for: short), "as long as the song: nothing new to ask")
        struct ByLength: FallbackLyricsSource {
            let name = "test"
            func find(_ query: TrackQuery) async -> LRCLIBRecord? { query.duration == 230 ? studioCopy(9, length: 1) : nil }
        }
        let found = await LyricsProvider(client: Copies(all: [])).studioCopy(for: query, from: ByLength(), lengths: AppleSongNames(fetch: { _ in json }))
        XCTAssertEqual(found?.record?.duration, 230)
        XCTAssertEqual(found?.studioOnly, true)
    }

    func testOnlyAnotherRecordingOfTheSongIsKnown() async throws {
        let query = TrackQuery(title: "Paper Boats (feat. Somebody) [Night Mix]", artist: "Some Singer & Somebody", album: "", duration: 300)
        let longer = studioCopy(4, name: "Paper Boats", artist: "Some Singer", length: 262), other = studioCopy(5, name: "Paper Boats", artist: "Nobody", length: 290)
        XCTAssertEqual(StudioTiming.otherRecording(among: [other, longer], for: query)?.id, 4)
        XCTAssertNil(StudioTiming.otherRecording(among: [other], for: query))
        let result = try await LyricsProvider(client: Copies(all: [other, longer])).lookup(query, anyLength: true)
        XCTAssertEqual(result.record?.id, 4)
        XCTAssertTrue(result.studioOnly)
    }

    func testRequestsToTheDatabaseTakeTurns() async throws {
        let pace = LRCLIBPace(gap: 0.05)
        let began = Date()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<5 { group.addTask { try await pace.turn() } }
            try await group.waitForAll()
        }
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(began), 0.19)
        await pace.hold(0.2)
        let held = Date()
        try await pace.turn()
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(held), 0.15)
    }

    func testAppleIsAskedInTheSongsOwnStore() {
        func store(_ title: String, _ artist: String) -> String { AppleSongNames.store(for: TrackQuery(title: title, artist: artist, album: "", duration: 200)) }
        XCTAssertEqual(store("アイドルパワー", "M!LK"), "jp")
        XCTAssertEqual(store("Rose", "양홍원"), "kr")
        XCTAssertEqual(store("友路", "Arvin"), "tw")
        XCTAssertEqual(store("Paper Boats", "Some Singer"), "us")
    }

    // MARK: Which recording a copy follows

    func testCopiesTimedTheSameWayAreOneGroupWhateverTheirLabel() {
        let chosen = studioCopy(1, length: 303)
        let others = [studioCopy(2, length: 261), studioCopy(3, length: 262), studioCopy(4, length: 260.5, shift: 0.4), studioCopy(5, length: 261, shift: 8), studioCopy(6, name: "Other", length: 261)]
        let group = StudioTiming.cluster(of: chosen, among: others)
        XCTAssertEqual(Set(group.map(\.id)), [1, 2, 3, 4], "a copy 8 s later, or another song, is not timed the same way")
    }

    func testACopyLabelledWithTheVideosLengthButTimedToTheStudioRecordingIsFound() throws {
        let labelled = studioCopy(1, length: 303)
        let all = [labelled, studioCopy(2, length: 303)] + (0..<5).map { studioCopy(10 + $0, length: 260 + Double($0 % 3)) }
        let estimate = try XCTUnwrap(StudioTiming.estimate(chosen: labelled, among: all, videoLength: 302))
        XCTAssertEqual(estimate.studioLength, 261, accuracy: 1)
        XCTAssertEqual(estimate.extra, 41, accuracy: 1)
        XCTAssertEqual(estimate.copies, 5)
    }

    func testCopiesThatAgreeWithTheVideoLengthSayNothingIsMissing() {
        let all = (0..<5).map { studioCopy($0, length: 303) }
        XCTAssertNil(StudioTiming.estimate(chosen: all[0], among: all, videoLength: 302))
    }

    func testOneCopyAgainstOneIsNotEnoughToCallTheVideosLabelWrong() {
        let labelled = studioCopy(1, length: 303)
        XCTAssertNil(StudioTiming.estimate(chosen: labelled, among: [labelled, studioCopy(2, length: 261)], videoLength: 302))
    }

    func testACopyAloneAtTheStudioLengthSaysHowMuchLongerTheVideoIs() throws {
        // A shorter song: its lines end at about 180 s of 207.
        let alone = studioCopy(1, length: 207, times: studioTimes.map { $0 * 0.75 })
        let estimate = try XCTUnwrap(StudioTiming.estimate(chosen: alone, among: [alone], videoLength: 257))
        XCTAssertEqual(estimate.extra, 50, accuracy: 0.5)
        XCTAssertEqual(estimate.studioLength, 207, accuracy: 0.5)
    }

    func testTheExtraMustLeaveRoomForTheLinesToEndInsideTheVideo() {
        // The studio lines end at 240.5 s; moved by 50 s they would run past a 280 s video.
        let alone = studioCopy(1, length: 230)
        XCTAssertNil(StudioTiming.estimate(chosen: alone, among: [alone], videoLength: 280))
    }

    func testALeadInOfAFewSecondsIsNotWorthMoving() {
        let alone = studioCopy(1, length: 261)
        XCTAssertNil(StudioTiming.estimate(chosen: alone, among: [alone], videoLength: 267))
    }

    func testThePickedCopyIsTheOneMostOthersAgreeWith() throws {
        let usual = (0..<3).map { studioCopy($0, length: 261 + Double($0)) }
        let odd = studioCopy(9, length: 262, shift: -9)
        let picked = try XCTUnwrap(StudioTiming.pick(among: [odd] + usual, for: mv, duration: 303))
        XCTAssertTrue(usual.map(\.id).contains(picked.id), "picked #\(picked.id)")
    }

    // MARK: The lookup for a video

    func testAVideoLongerThanEveryCopyGetsTheStudioCopyAndSaysSo() async throws {
        let source = Copies(all: (0..<3).map { studioCopy($0, length: 260 + Double($0)) })
        let result = try await LyricsProvider(client: source).lookupVideo(mv, duration: 303)
        XCTAssertNotNil(result.record)
        XCTAssertTrue(result.studioOnly)
        XCTAssertTrue(result.trace.contains { $0.contains("studio recording's timing") })
    }

    func testACopyThatFitsTheLengthIsNotCalledStudioOnly() async throws {
        let source = Copies(all: [studioCopy(1, length: 302)])
        let result = try await LyricsProvider(client: source).lookupVideo(mv, duration: 303)
        XCTAssertEqual(result.record?.id, 1)
        XCTAssertFalse(result.studioOnly)
    }

    /// Kept under the name the singer has abroad only.
    private struct Abroad: LyricsSource, SongNameSource {
        let copies: [LRCLIBRecord]
        func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { nil }
        func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] {
            [title, artist, query].compactMap { $0 }.joined(separator: " ").contains("FAKE BAND") ? copies : []
        }
        func names(for query: TrackQuery, isVideo: Bool) async -> [TrackQuery] {
            [TrackQuery(title: "Paper Sky", artist: "FAKE BAND", album: "", duration: query.duration)]
        }
    }

    func testAVideoIsLookedForByTheNameTheSongHasAbroad() async throws {
        let source = Abroad(copies: (0..<3).map { studioCopy($0, name: "Paper Sky", artist: "FAKE BAND", length: 260 + Double($0)) })
        let video = YouTubeTitle.VideoText(title: "가짜밴드 - Paper Sky MV", channel: "가짜밴드")
        let query = TrackQuery(title: "Paper Sky", artist: "가짜밴드", album: "", duration: 303)
        let found = try await LyricsProvider(client: source).lookupVideo(video, query: query, words: [], names: source)
        XCTAssertNotNil(found.record, found.trace.joined(separator: "\n"))
        XCTAssertTrue(found.studioOnly)
        let without = try await LyricsProvider(client: source).lookupVideo(video, query: query, words: [], names: nil)
        XCTAssertNil(without.record)
    }

    func testNothingIsInventedWhenNoCopyIsTheSong() async throws {
        let source = Copies(all: [studioCopy(1, name: "Another Song", length: 261)])
        let result = try await LyricsProvider(client: source).lookupVideo(mv, duration: 303)
        XCTAssertNil(result.record)
        XCTAssertFalse(result.studioOnly)
    }

    // MARK: Copies with their credits left off

    /// A copy built from rows of time and text.
    private func textCopy(_ id: Int, length: Double, rows: [(Double, String)]) -> LRCLIBRecord {
        let text = rows.map { time, line in
            String(format: "[%02d:%05.2f]", Int(time) / 60, time.truncatingRemainder(dividingBy: 60)) + line
        }.joined(separator: "\n")
        return LRCLIBRecord(id: id, trackName: "退後", artistName: "Jay Chou", albumName: nil, duration: length, plainLyrics: nil, syncedLyrics: text)
    }

    func testACopyWithoutItsCreditsStillBelongsToTheCopiesTimedTheSameWay() {
        // The usual copies carry credits first and a block of thanks last, a second or so apart; the rebuilt copy has only the song.
        let sung = studioTimes.enumerated().map { ($1, "made up line number \($0)") }
        let credits = (0..<4).map { (Double($0), "credit \($0) : someone") }
        let thanks = (0..<4).map { (262.0 + Double($0), "thanks \($0) to everyone who helped") }
        let usual = [1, 2, 3].map { textCopy($0, length: 260 + Double($0) - 1, rows: credits + sung + thanks) }
        let rebuilt = textCopy(9, length: 303, rows: sung.map { ($0.0 + 0.3, $0.1) })
        XCTAssertEqual(Set(StudioTiming.cluster(of: rebuilt, among: usual).map(\.id)), [1, 2, 3, 9])
        let estimate = StudioTiming.estimate(chosen: rebuilt, among: usual + [rebuilt], videoLength: 303)
        XCTAssertEqual(estimate?.studioLength, 261)
        XCTAssertEqual(estimate?.copies, 3)
    }

    func testACopyTimedAnotherWayDoesNotJoinThem() {
        let sung = studioTimes.enumerated().map { ($1, "made up line number \($0)") }
        let usual = textCopy(1, length: 261, rows: sung)
        let later = textCopy(2, length: 303, rows: sung.map { ($0.0 + 40, $0.1) })
        XCTAssertEqual(StudioTiming.cluster(of: usual, among: [later]).map(\.id), [1])
        // Too little in common to say anything.
        let few = textCopy(3, length: 261, rows: Array(sung.prefix(4)))
        XCTAssertEqual(StudioTiming.cluster(of: usual, among: [few]).map(\.id), [1])
    }
}
