// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// A made-up KRC file (scrambled and compressed the way Kugou sends it): a title line, a credit,
/// five sung lines (one with a single word, one in Chinese) and a publisher line at the end.
private let fixture = "a3JjMTjbNCfvXLdnRerIJ0hcwO3dgxRmlOLdGkt9KLzJgCblygZDMwtNURTGSHQ+O7W0sP8XXDcr0HX46kH2sNZt0NDWs+eT8XEoP6sWncHe3fRXqxp+h4TraSdGspCeYqG1hB5Ca1R3JPAzfcg7n1Keln+DGum0vAwdIQDlSwrB/SQLRn8Q7KnDACOkCW+Wj+vFy9tTdD6gS6h6e1UtS844JiGhGFBcHyt79aX4PKX5x14+vdlR9H+zQ+YSwBSPmYxPNxZ2EukiZ34q3OYn3HyMMp2JLl6Q0ZmAmJ4F041XAIGLIiJ0EW4EZUlf1JsL2Uo0x5q2FfN58pkmMsKPetAvb8mxMx8="

final class KRCTests: XCTestCase {
    func testTheScrambledFileIsReadBack() throws {
        let text = try XCTUnwrap(KRC.decode(base64: fixture))
        XCTAssertTrue(text.contains("[5000,2000]<0,400,0>Hello <400,600,0>dark <1000,1000,0>room"), text)
        XCTAssertFalse(text.hasPrefix("\u{FEFF}"))
    }

    func testSomethingThatIsNotKRCIsRefused() {
        XCTAssertNil(KRC.decode(base64: "not base64 at all"))
        XCTAssertNil(KRC.decode(base64: Data("plain text, not scrambled".utf8).base64EncodedString()))
    }

    func testEveryWordKeepsItsOwnTime() throws {
        let text = try XCTUnwrap(KRC.decode(base64: fixture))
        let lrc = try XCTUnwrap(KRC.enhancedLRC(from: text, title: "Night Song", artist: "Band"))
        let lines = LRC.parse(lrc)
        XCTAssertEqual(lines.map(\.text), ["Hello dark room", "I wait here", "Plain", "你好", "One more"], lrc)
        XCTAssertEqual(lines[0].time, 5.0, accuracy: 0.001)
        XCTAssertEqual(lines[0].words.map(\.time).map { ($0 * 100).rounded() / 100 }, [5.0, 5.4, 6.0])
        XCTAssertEqual(lines[0].words.map(\.text), ["Hello ", "dark ", "room"])
        XCTAssertEqual(lines[3].words.map(\.text), ["你", "好"])
        XCTAssertEqual(lines[3].words[1].time, 17.5, accuracy: 0.001)
        // A line with one word has no word timing to show, but keeps its time.
        XCTAssertEqual(lines[2].time, 12.0, accuracy: 0.001)
        XCTAssertTrue(lines[2].words.isEmpty)
    }

    func testCreditsAndTheTitleLineAreLeftOutButNotLyricsWithAColon() throws {
        let krc = """
        [ti:x]
        [0,100]<0,100,0>Night Song - Band
        [200,100]<0,100,0>作词：某人
        [300,100]<0,100,0>Written by：Someone
        [5000,1000]<0,500,0>He said: <500,500,0>go
        [7000,1000]<0,500,0>Second <500,500,0>line
        [9000,1000]<0,500,0>Third <500,500,0>line
        """
        let lrc = try XCTUnwrap(KRC.enhancedLRC(from: krc, title: "Night Song", artist: "Band"))
        XCTAssertEqual(LRC.parse(lrc).map(\.text), ["He said: go", "Second line", "Third line"])
    }

    func testAHeadingThatNamesTheSongALittleDifferentlyDoesNotLetTheCreditsThrough() throws {
        // Filed as "Film Name·Night Song", but the copy's own heading says only "Band - Night Song".
        let krc = """
        [0,100]<0,100,0>Band - Night <100,100,0>Song
        [200,100]<0,100,0>作词：某人
        [300,100]<0,100,0>作曲：某人
        [400,100]<0,100,0>混音：某人
        [5000,1000]<0,500,0>First <500,500,0>line
        [7000,1000]<0,500,0>Second <500,500,0>line
        [9000,1000]<0,500,0>Third <500,500,0>line
        """
        let lrc = try XCTUnwrap(KRC.enhancedLRC(from: krc, title: "Film Name·Night Song", artist: "Band"))
        XCTAssertEqual(LRC.parse(lrc).map(\.text), ["First line", "Second line", "Third line"], lrc)
    }

    func testAHeadingNobodyRecognisesIsLeftOutWhenTheCreditsFollowIt() throws {
        let krc = """
        [0,100]<0,100,0>《Some <100,100,0>Name》
        [200,100]<0,100,0>作词：某人
        [300,100]<0,100,0>编曲：某人
        [5000,1000]<0,500,0>First <500,500,0>line
        [7000,1000]<0,500,0>Second <500,500,0>line
        [9000,1000]<0,500,0>Third <500,500,0>line
        """
        let lrc = try XCTUnwrap(KRC.enhancedLRC(from: krc, title: "Night Song", artist: "Band"))
        XCTAssertEqual(LRC.parse(lrc).map(\.text), ["First line", "Second line", "Third line"], lrc)
    }

    func testAFirstSungLineBeforeAColonLineIsKept() throws {
        // The line after it only looks like a label (full-width colon), which is not a credit.
        let krc = """
        [1000,1000]<0,500,0>First <500,500,0>line
        [3000,1000]<0,500,0>他说：<500,500,0>走吧
        [5000,1000]<0,500,0>Third <500,500,0>line
        [7000,1000]<0,500,0>Fourth <500,500,0>line
        """
        let lrc = try XCTUnwrap(KRC.enhancedLRC(from: krc, title: "Night Song", artist: "Band"))
        XCTAssertEqual(LRC.parse(lrc).map(\.text).first, "First line", lrc)
    }

    func testAMachineMadeCoverIsNotACopyOfTheSong() {
        let cover = """
        [0,100]<0,100,0>「本歌曲翻唱由某某提供 <100,100,0>一键翻唱如此简单！
        [5000,1000]<0,500,0>First <500,500,0>line
        [7000,1000]<0,500,0>Second <500,500,0>line
        [9000,1000]<0,500,0>Third <500,500,0>line
        """
        XCTAssertNil(KRC.enhancedLRC(from: cover, title: "Night Song", artist: "Band"))
        let english = """
        [0,100]<0,100,0>Cover by <100,100,0>Someone
        [5000,1000]<0,500,0>First <500,500,0>line
        [7000,1000]<0,500,0>Second <500,500,0>line
        [9000,1000]<0,500,0>Third <500,500,0>line
        """
        XCTAssertNil(KRC.enhancedLRC(from: english, title: "Night Song", artist: "Band"))
    }

    func testASungLineThatMentionsCoversFarFromTheTopStays() throws {
        let krc = """
        [5000,1000]<0,500,0>First <500,500,0>line
        [7000,1000]<0,500,0>Second <500,500,0>line
        [9000,1000]<0,500,0>Third <500,500,0>line
        [11000,1000]<0,500,0>Cover by <500,500,0>night
        """
        XCTAssertEqual(LRC.parse(try XCTUnwrap(KRC.enhancedLRC(from: krc, title: "Night Song", artist: "Band"))).count, 4)
    }

    func testALeadingRunOfLabelledLinesIsLeftOut() throws {
        let krc = """
        [0,100]<0,100,0>Night Song (EDM Remix) - Band
        [200,100]<0,100,0>Synthesizer：FRANTS
        [300,100]<0,100,0>Lyrics by：A/B
        [5000,1000]<0,500,0>First <500,500,0>line
        [7000,1000]<0,500,0>Second <500,500,0>line
        [9000,1000]<0,500,0>Third <500,500,0>line
        """
        let lrc = try XCTUnwrap(KRC.enhancedLRC(from: krc, title: "Night Song", artist: "Band"))
        XCTAssertEqual(LRC.parse(lrc).map(\.text), ["First line", "Second line", "Third line"])
    }

    func testTooFewLinesIsNotASong() {
        XCTAssertNil(KRC.enhancedLRC(from: "[5000,1000]<0,500,0>One <500,500,0>line\n[7000,1000]<0,500,0>Two <500,500,0>lines"))
    }

    func testALineWithoutWordTagsKeepsItsText() throws {
        let krc = "[1000,1000]one\n[3000,1000]two\n[5000,1000]three"
        let lrc = try XCTUnwrap(KRC.enhancedLRC(from: krc))
        XCTAssertEqual(LRC.parse(lrc).map(\.text), ["one", "two", "three"])
    }
}

final class KugouSourceTests: XCTestCase {
    private let searchJSON = """
    {"status":200,"info":"OK","candidates":[
      {"id":"111","accesskey":"AAA","singer":"Band","song":"Night Song","duration":259000,"score":60},
      {"id":222,"accesskey":"BBB","singer":"Other","song":"Night Song","duration":259000,"score":90},
      {"id":"333","accesskey":"CCC","singer":"Band","song":"Night Song (Live)","duration":301000,"score":70},
      {"id":"444","accesskey":"DDD","singer":"Band","song":"Night Song","duration":262500,"score":80},
      {"id":"555","accesskey":"EEE","singer":"Band","song":"Day Song","duration":259000,"score":99}
    ]}
    """

    func testSearchAnswersAreRead() {
        let found = KugouSource.parseSearch(Data(searchJSON.utf8))
        XCTAssertEqual(found.map(\.id), ["111", "222", "333", "444", "555"])
        XCTAssertEqual(found[0].accessKey, "AAA")
        XCTAssertEqual(found[0].seconds, 259, accuracy: 0.001)
        XCTAssertTrue(KugouSource.parseSearch(Data("{\"status\":200}".utf8)).isEmpty)
        XCTAssertTrue(KugouSource.parseSearch(Data("nonsense".utf8)).isEmpty)
    }

    func testOnlyThePlayingSongIsPicked() {
        let found = KugouSource.parseSearch(Data(searchJSON.utf8))
        let query = TrackQuery(title: "Night Song", artist: "Band", album: "", duration: 259)
        // Same artist and title, within a few seconds. Not the other artist, the other title, or the 301 s live cut.
        XCTAssertEqual(KugouSource.pick(found, for: query).map(\.id), ["111", "444"])
    }

    func testTheClosestLengthComesFirst() {
        let found = KugouSource.parseSearch(Data(searchJSON.utf8))
        let query = TrackQuery(title: "Night Song", artist: "Band", album: "", duration: 262)
        XCTAssertEqual(KugouSource.pick(found, for: query).first?.id, "444")
    }

    func testARemixOrLiveCutIsNotTheSong() {
        let json = """
        {"candidates":[
          {"id":"1","accesskey":"A","singer":"Band","song":"Night Song (EDM Remix)","duration":259000,"score":90},
          {"id":"2","accesskey":"B","singer":"Band","song":"Night Song - Radio Edit","duration":259000,"score":90},
          {"id":"3","accesskey":"C","singer":"Band","song":"Night Song (Live)","duration":259000,"score":90},
          {"id":"4","accesskey":"D","singer":"Band","song":"Night Song","duration":259000,"score":10}
        ]}
        """
        let found = KugouSource.parseSearch(Data(json.utf8))
        XCTAssertEqual(KugouSource.pick(found, for: TrackQuery(title: "Night Song", artist: "Band", album: "", duration: 259)).map(\.id), ["4"])
        // A title that asks for the live cut gets it (and the plain one).
        XCTAssertEqual(
            Set(KugouSource.pick(found, for: TrackQuery(title: "Night Song (Live)", artist: "Band", album: "", duration: 259)).map(\.id)),
            ["3", "4"]
        )
        // A word inside a title is not a version: "Credit" holds "edit".
        XCTAssertEqual(KugouSource.qualifiers(in: "Credit Card"), [])
        XCTAssertEqual(KugouSource.qualifiers(in: "Song (Acoustic Version)"), ["acoustic"])
    }

    func testNothingIsPickedWithoutALength() {
        let found = KugouSource.parseSearch(Data(searchJSON.utf8))
        XCTAssertTrue(KugouSource.pick(found, for: TrackQuery(title: "Night Song", artist: "Band", album: "", duration: 0)).isEmpty)
    }

    func testADownloadAnswerBecomesWordTimedLyrics() throws {
        let answer = "{\"status\":200,\"fmt\":\"krc\",\"content\":\"\(fixture)\"}"
        let lrc = try XCTUnwrap(KugouSource.parseDownload(Data(answer.utf8), title: "Night Song", artist: "Band"))
        XCTAssertEqual(LRC.parse(lrc).count, 5)
        XCTAssertNil(KugouSource.parseDownload(Data("{\"status\":200,\"content\":\"\"}".utf8)))
    }

    func testTheRequestsAreForTheRightService() throws {
        let search = KugouSource.searchRequest("Band - Night Song", duration: 259)
        let url = try XCTUnwrap(search.url?.absoluteString)
        XCTAssertTrue(url.hasPrefix("https://lyrics.kugou.com/search?"), url)
        XCTAssertTrue(url.contains("duration=259000"), url)
        XCTAssertTrue(url.contains("keyword=Band%20-%20Night%20Song"), url)
        let download = try XCTUnwrap(KugouSource.downloadRequest(id: "111", accessKey: "AAA").url?.absoluteString)
        XCTAssertTrue(download.contains("fmt=krc") && download.contains("accesskey=AAA"), download)
    }

    func testTheSourcesAreNamedByTheirNumbers() {
        XCTAssertEqual(LyricSourceName.name(forRecordID: 42), "LRCLIB #42")
        XCTAssertEqual(LyricSourceName.name(forRecordID: -1234), "NetEase")
        XCTAssertEqual(LyricSourceName.name(forRecordID: LyricSourceName.kugouBase - 34988004), "Kugou")
    }

    func testAnEnabledSourceThatFindsNothingFailsQuietly() async {
        let source = KugouSource { _ in throw LyricsError.invalidResponse }
        let found = await source.find(TrackQuery(title: "Night Song", artist: "Band", album: "", duration: 259))
        XCTAssertNil(found)
    }

    func testTheWholeLookupThroughTheSource() async throws {
        let answers: [String: String] = [
            "search": searchJSON,
            "download": "{\"status\":200,\"content\":\"\(fixture)\"}",
        ]
        let source = KugouSource { request in
            let key = request.url?.path.contains("search") == true ? "search" : "download"
            return Data(try XCTUnwrap(answers[key]).utf8)
        }
        let record = await source.find(TrackQuery(title: "Night Song", artist: "Band", album: "", duration: 259))
        XCTAssertEqual(record?.id, LyricSourceName.kugouBase - 111)
        XCTAssertEqual(record.map(WordTimingUpgrade.hasWords), true)
    }
}

private func sample(_ lrc: String, id: Int) -> LRCLIBRecord {
    LRCLIBRecord(id: id, trackName: "Night Song", artistName: "Band", albumName: "Al", duration: 259, instrumental: false, plainLyrics: nil, syncedLyrics: lrc)
}

private let lineTimed = """
[00:10.00]Hello dark room
[00:14.00]I wait here
[00:18.00]The night is long
[00:22.00]And so am I
[00:26.00]Hold on to me
[00:30.00]Hold on tonight
"""

private func wordTimed(shift: Double = 0.3, text: [String]? = nil) -> String {
    let words = text ?? ["Hello dark room", "I wait here", "The night is long", "And so am I", "Hold on to me", "Hold on tonight"]
    return words.enumerated().map { index, line in
        let start = 10.0 + Double(index) * 4 + shift
        let parts = line.split(separator: " ")
        let tags = parts.enumerated().map { i, word in
            "<00:" + String(format: "%05.2f", start + Double(i) * 0.4) + ">" + word + (i < parts.count - 1 ? " " : "")
        }.joined()
        return "[00:" + String(format: "%05.2f", start) + "]" + tags
    }.joined(separator: "\n")
}

final class WordTimingUpgradeTests: XCTestCase {
    func testLineTimingAloneHasNoWords() {
        XCTAssertFalse(WordTimingUpgrade.hasWords(sample(lineTimed, id: 1)))
        XCTAssertTrue(WordTimingUpgrade.hasWords(sample(wordTimed(), id: -5)))
    }

    func testTheSameLyricsTimedAlikeAreSwappedForTheWordTimedCopy() throws {
        let base = sample(lineTimed, id: 7)
        let better = try XCTUnwrap(WordTimingUpgrade.upgraded(base, with: sample(wordTimed(), id: -5)))
        XCTAssertEqual(better.id, -5)
        XCTAssertEqual(better.duration, 259, "keeps the length LRCLIB knows")
        XCTAssertTrue(WordTimingUpgrade.hasWords(better))
    }

    func testALongLineSplitInTwoStillMatches() throws {
        // The word-timed copy breaks each long line in two; LRCLIB's keeps it whole.
        let base = """
        [00:10.00]When my depression works the graveyard shift
        [00:14.00]I wait here in the dark
        [00:18.00]The night is long and so am I
        [00:22.00]Hold on to me tonight
        [00:26.00]Hold on to me
        """
        let split = """
        [00:10.20]<00:10.20>When <00:10.60>my <00:11.00>depression
        [00:12.40]<00:12.40>works <00:12.80>the <00:13.20>graveyard <00:13.60>shift
        [00:14.20]<00:14.20>I <00:14.60>wait <00:15.00>here <00:15.40>in <00:15.80>the <00:16.20>dark
        [00:18.20]<00:18.20>The <00:18.60>night <00:19.00>is <00:19.40>long <00:19.80>and <00:20.20>so <00:20.60>am <00:21.00>I
        [00:22.20]<00:22.20>Hold <00:22.60>on <00:23.00>to <00:23.40>me <00:23.80>tonight
        [00:26.20]<00:26.20>Hold <00:26.60>on <00:27.00>to <00:27.40>me
        """
        XCTAssertNotNil(WordTimingUpgrade.upgraded(sample(base, id: 7), with: sample(split, id: -5)))
    }

    func testDifferentLyricsAreNotSwapped() {
        let other = wordTimed(text: ["Totally other words", "Nothing alike here", "Another line again", "Somewhere else", "Far away now", "Not the same"])
        XCTAssertNil(WordTimingUpgrade.upgraded(sample(lineTimed, id: 7), with: sample(other, id: -5)))
    }

    func testACopyTimedMuchLaterIsNotSwapped() {
        XCTAssertNil(WordTimingUpgrade.upgraded(sample(lineTimed, id: 7), with: sample(wordTimed(shift: 2.5), id: -5)))
    }

    func testACopyWithoutWordsIsNotAnUpgrade() {
        XCTAssertNil(WordTimingUpgrade.upgraded(sample(lineTimed, id: 7), with: sample(lineTimed, id: -5)))
    }
}

private struct KgStubSource: LyricsSource {
    var getResult: Result<LRCLIBRecord?, Error> = .success(nil)
    func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { try getResult.get() }
    func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] { [] }
}

private struct KgStubWords: FallbackLyricsSource {
    let name = "Stub"
    var givesWordTiming: Bool { true }
    var record: LRCLIBRecord?
    func find(_ query: TrackQuery) async -> LRCLIBRecord? { record }
}

final class WordTimingLookupTests: XCTestCase {
    private let query = TrackQuery(title: "Night Song", artist: "Band", album: "Al", duration: 259)

    func testAWordTimedCopyThatAgreesReplacesLRCLIBsLineTimedOne() async throws {
        let provider = LyricsProvider(client: KgStubSource(getResult: .success(sample(lineTimed, id: 7))))
        let result = try await provider.lookup(query, words: KgStubWords(record: sample(wordTimed(), id: -5)))
        XCTAssertEqual(result.record?.id, -5)
        XCTAssertTrue(result.trace.contains { $0.contains("Stub: a word-timed copy") })
    }

    func testADisagreeingCopyLeavesLRCLIBsAlone() async throws {
        let provider = LyricsProvider(client: KgStubSource(getResult: .success(sample(lineTimed, id: 7))))
        let other = wordTimed(text: ["Totally other words", "Nothing alike here", "Another line again", "Somewhere else", "Far away now", "Not the same"])
        let result = try await provider.lookup(query, words: KgStubWords(record: sample(other, id: -5)))
        XCTAssertEqual(result.record?.id, 7)
        XCTAssertTrue(result.trace.contains { $0.contains("Stub: a word-timed copy, but it does not agree") })
    }

    func testACopyThreeSecondsAwayHasItsWordsMovedOntoLRCLIBsLines() async throws {
        // The same lyrics, cut so that every line stands three seconds from LRCLIB's: the words are kept and the
        // lines follow the copy that was chosen for the length of the song playing.
        let provider = LyricsProvider(client: KgStubSource(getResult: .success(sample(lineTimed, id: 7))))
        let result = try await provider.lookup(query, words: KgStubWords(record: sample(wordTimed(shift: 3), id: -5)))
        let found = try XCTUnwrap(result.record)
        XCTAssertEqual(found.id, -5)
        XCTAssertTrue(WordTimingUpgrade.hasWords(found))
        XCTAssertEqual(LRC.parse(try XCTUnwrap(found.syncedLyrics))[0].time, 10.0, accuracy: 0.011)
    }

    func testNothingIsAskedWhenLRCLIBsCopyAlreadyHasWords() async throws {
        let provider = LyricsProvider(client: KgStubSource(getResult: .success(sample(wordTimed(), id: 7))))
        let result = try await provider.lookup(query, words: KgStubWords(record: sample(wordTimed(), id: -5)))
        XCTAssertEqual(result.record?.id, 7)
        XCTAssertFalse(result.trace.contains { $0.contains("Stub") })
    }

    func testTheChainTriesEachSourceInTurn() async {
        let first = KgStubWords(record: nil)
        let second = KgStubWords(record: sample(wordTimed(), id: -9))
        let found = await FallbackChain([first, second]).find(query)
        XCTAssertEqual(found?.id, -9)
        XCTAssertEqual(FallbackChain([first, second]).name, "Stub and Stub")
    }
}

private final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [String] = []
    func add(_ url: String) { lock.lock(); urls.append(url); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return urls }
}

final class KugouScriptTests: XCTestCase {
    func testAChineseTitleIsSearchedForInBothScripts() {
        let query = TrackQuery(title: "後來", artist: "劉若英", album: "", duration: 259)
        XCTAssertEqual(KugouSource.keywords(for: query), ["劉若英 - 後來", "刘若英 - 后来"])
        XCTAssertEqual(KugouSource.keywords(for: TrackQuery(title: "Night Song", artist: "Band", album: "", duration: 259)), ["Band - Night Song"])
        XCTAssertEqual(KugouSource.keywords(for: TrackQuery(title: "夜曲", artist: "", album: "", duration: 259)), ["夜曲"])
    }

    func testATraditionalSpellingKugouDoesNotKnowFindsTheSimplifiedOne() async throws {
        let found = """
        {"status":200,"candidates":[{"id":"9","accesskey":"K","singer":"刘若英","song":"后来","duration":259000,"score":80}]}
        """
        let answer = "{\"status\":200,\"fmt\":\"krc\",\"content\":\"\(fixture)\"}"
        let asked = Asked()
        let source = KugouSource(fetch: { request in
            let url = request.url?.absoluteString.removingPercentEncoding ?? ""
            asked.add(url)
            if url.contains("/search") { return Data((url.contains("後來") ? "{\"status\":200,\"candidates\":[]}" : found).utf8) }
            return Data(answer.utf8)
        })
        let record = await source.find(TrackQuery(title: "後來", artist: "劉若英", album: "", duration: 259))
        let copy = try XCTUnwrap(record)
        XCTAssertTrue(WordTimingUpgrade.hasWords(copy))
        XCTAssertEqual(asked.all.filter { $0.contains("/search") }.count, 2)
    }

    func testTheSimplifiedSearchIsNotMadeWhenTheFirstOneFoundTheSong() async {
        let found = """
        {"status":200,"candidates":[{"id":"9","accesskey":"K","singer":"刘若英","song":"后来","duration":259000,"score":80}]}
        """
        let answer = "{\"status\":200,\"fmt\":\"krc\",\"content\":\"\(fixture)\"}"
        let asked = Asked()
        let source = KugouSource(fetch: { request in
            let url = request.url?.absoluteString ?? ""
            asked.add(url)
            return Data((url.contains("/search") ? found : answer).utf8)
        })
        let record = await source.find(TrackQuery(title: "後來", artist: "劉若英", album: "", duration: 259))
        XCTAssertNotNil(record)
        XCTAssertEqual(asked.all.filter { $0.contains("/search") }.count, 1)
    }
}
