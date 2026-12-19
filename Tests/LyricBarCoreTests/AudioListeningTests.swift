// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class AudioListeningTests: XCTestCase {
    // Made-up lines: the repository must not hold real lyrics.
    private let sung = [
        "midnight skyline burning bright", "carry every secret downtown", "whisper through the broken window",
        "silver thunder rolling slowly", "paper airplane crashing softly", "velvet shadows dancing backwards",
        "golden whiskey melting sunrise", "lantern shadows chasing heartbeats", "crimson oceans swallowing planets",
        "marble staircase leading nowhere", "tangled wires humming lullabies", "frozen carousel spinning forever",
        "thirsty rivers searching mountains", "restless engines dreaming highways", "hollow cathedral echoing thunder",
        "copper balloons drifting upstairs", "wandering compass spinning northward", "scarlet harbour breathing quietly"
    ]

    private func timed(start: Double = 14, gap: Double = 6) -> [(time: Double, text: String)] {
        sung.enumerated().map { (time: start + Double($0.offset) * gap, text: $0.element) }
    }

    /// What recognition would hear in one window: every line sung `shift` seconds after its lyric time.
    private func window(of lines: [(time: Double, text: String)], from start: Double, length: Double,
                        shift: Double, skipEvery: Int = 0) -> [(time: Double, text: String)] {
        var out: [(time: Double, text: String)] = []
        for (index, line) in lines.enumerated() where skipEvery == 0 || index % skipEvery != 0 {
            for (k, word) in line.text.split(separator: " ").enumerated() {
                let at = line.time + shift + Double(k) * 0.45 - start
                if at >= 0, at <= length { out.append((time: at, text: String(word))) }
            }
        }
        return out
    }

    private func listen(_ lines: [(time: Double, text: String)], starts: [Double], shift: Double,
                        skipEvery: Int = 0) -> ListenedWords {
        var heard = ListenedWords()
        for start in starts {
            heard.add(start: start, length: AudioListening.windowLength,
                      segments: window(of: lines, from: start, length: AudioListening.windowLength, shift: shift, skipEvery: skipEvery))
        }
        return heard
    }

    func testWordsHeardLateGiveAPositiveShift() throws {
        let lines = timed()
        let heard = listen(lines, starts: [20], shift: 1.3)
        let estimate = try XCTUnwrap(AudioListening.estimate(lines: lines, listened: heard))
        XCTAssertEqual(estimate.offset, 1.3, accuracy: 0.3)
        XCTAssertGreaterThanOrEqual(estimate.agreeing, AudioListening.minimumAgreeing)
    }

    func testWordsHeardEarlyGiveANegativeShift() throws {
        let lines = timed()
        let heard = listen(lines, starts: [30], shift: -2.1)
        let estimate = try XCTUnwrap(AudioListening.estimate(lines: lines, listened: heard))
        XCTAssertEqual(estimate.offset, -2.1, accuracy: 0.3)
    }

    func testLinesOutsideTheListenedStretchAreNotHeldAgainstIt() throws {
        let lines = timed()
        // 40 seconds of an 18-line, 108-second song: about a third of the lines.
        let heard = listen(lines, starts: [50], shift: 0.9)
        let estimate = try XCTUnwrap(AudioListening.estimate(lines: lines, listened: heard))
        XCTAssertLessThanOrEqual(estimate.tested, 10)
        XCTAssertEqual(estimate.offset, 0.9, accuracy: 0.3)
    }

    func testItSurvivesRecognitionThatMissesEveryThirdLine() throws {
        let lines = timed()
        let heard = listen(lines, starts: [20, 60], shift: 1.6, skipEvery: 3)
        let estimate = try XCTUnwrap(AudioListening.estimate(lines: lines, listened: heard))
        XCTAssertEqual(estimate.offset, 1.6, accuracy: 0.3)
    }

    func testSomethingElseBeingSungSaysNothing() {
        let lines = timed()
        let other = [
            "welcome back everybody today we are cooking", "first boil water then add salt generously",
            "stir occasionally while chopping garlic onions", "finally serve immediately with parmesan cheese",
            "remember to taste before you season everything", "thanks for watching see you next week"
        ]
        var heard = ListenedWords()
        var segments: [(time: Double, text: String)] = []
        for (i, text) in other.enumerated() {
            for (k, word) in text.split(separator: " ").enumerated() {
                segments.append((time: Double(i) * 6 + Double(k) * 0.45, text: String(word)))
            }
        }
        heard.add(start: 20, length: 40, segments: segments)
        XCTAssertNil(AudioListening.estimate(lines: lines, listened: heard))
    }

    func testNothingHeardSaysNothing() {
        XCTAssertNil(AudioListening.estimate(lines: timed(), listened: ListenedWords()))
    }

    func testListeningToTheSamePartAgainReplacesWhatWasHeard() {
        var heard = ListenedWords()
        heard.add(start: 10, length: 40, segments: [(time: 1, text: "old"), (time: 25, text: "mid")])
        heard.add(start: 30, length: 40, segments: [(time: 2, text: "new")])
        // "mid" was at 35 s, inside the part heard again, so only what the second time heard is kept there.
        XCTAssertEqual(heard.words.map(\.text), ["old", "new"])
        XCTAssertEqual(heard.spans, [10...70])
        XCTAssertEqual(heard.seconds, 60, accuracy: 0.001)
    }

    func testWordsAreKeptOnTheSongsOwnClock() {
        var heard = ListenedWords()
        heard.add(start: 100, length: 40, segments: [(time: 3.5, text: "hello"), (time: 41, text: "late"), (time: -1, text: "early")])
        XCTAssertEqual(heard.words, [CaptionWord(time: 103.5, text: "hello")])
    }

    // MARK: When to believe it

    private func estimate(_ offset: Double, agreeing: Int) -> AlignmentEstimate {
        AlignmentEstimate(offset: offset, agreeing: agreeing, tested: 12)
    }

    func testOneWeakWindowAsksForMoreListening() {
        XCTAssertEqual(AudioListening.verdict(previous: nil, latest: estimate(1.2, agreeing: 5)), .needMore)
        XCTAssertEqual(AudioListening.verdict(previous: nil, latest: nil), .needMore)
    }

    func testTwoWindowsThatAgreeAreBelieved() {
        let first = estimate(1.1, agreeing: 4)
        let second = estimate(1.4, agreeing: 6)
        XCTAssertEqual(AudioListening.verdict(previous: first, latest: second), .move(second))
    }

    func testTwoWindowsThatDisagreeAreNot() {
        XCTAssertEqual(AudioListening.verdict(previous: estimate(1.1, agreeing: 5), latest: estimate(3.0, agreeing: 5)), .needMore)
    }

    func testManyLinesAgreeingAtOnceAreBelievedAtOnce() {
        let strong = estimate(-1.8, agreeing: AudioListening.strongAgreeing)
        XCTAssertEqual(AudioListening.verdict(previous: nil, latest: strong), .move(strong))
    }

    func testTooFewLinesAreNeverBelievedEvenWhenSteady() {
        let weak = estimate(1.0, agreeing: 3)
        XCTAssertEqual(AudioListening.verdict(previous: weak, latest: weak), .needMore)
    }

    func testASmallShiftMeansTheLyricsAlreadyFit() {
        let tiny = estimate(0.2, agreeing: 8)
        XCTAssertEqual(AudioListening.verdict(previous: nil, latest: tiny), .fits(tiny))
    }

    func testTheWholeThingOnASongOneSecondOff() throws {
        let lines = timed()
        var before: AlignmentEstimate?
        var verdict = AudioListening.Verdict.needMore
        var heard = ListenedWords()
        for start in [20.0, 60.0] {
            heard.add(start: start, length: AudioListening.windowLength,
                      segments: window(of: lines, from: start, length: AudioListening.windowLength, shift: 1.0))
            let now = AudioListening.estimate(lines: lines, listened: heard)
            verdict = AudioListening.verdict(previous: before, latest: now)
            before = now
            if case .move = verdict { break }
        }
        guard case .move(let found) = verdict else { return XCTFail("expected a shift, got \(verdict)") }
        XCTAssertEqual(found.offset, 1.0, accuracy: 0.3)
    }

    // MARK: Which language to listen in

    func testTheLanguageFollowsTheWritingOfTheLyrics() {
        XCTAssertEqual(AudioListening.language(of: ["midnight skyline burning bright", "carry every secret"]), "en-US")
        XCTAssertEqual(AudioListening.language(of: ["夜に駆ける", "君の声が聞こえる"]), "ja-JP")
        XCTAssertEqual(AudioListening.language(of: ["我们的故事", "在风中飘荡"]), "zh-CN")
        XCTAssertEqual(AudioListening.language(of: ["너를 사랑해", "우리 함께"]), "ko-KR")
        XCTAssertNil(AudioListening.language(of: ["", "  "]))
    }

    func testAMacWithoutOneChineseModelIsTriedWithTheOthers() {
        XCTAssertEqual(AudioListening.languageCandidates(for: "zh-CN"), ["zh-CN", "zh-TW", "zh-HK"])
        XCTAssertEqual(AudioListening.languageCandidates(for: "zh-TW").first, "zh-TW")
        XCTAssertEqual(AudioListening.languageCandidates(for: "en-US").first, "en-US")
        XCTAssertTrue(AudioListening.languageCandidates(for: "en-US").contains("en-GB"))
        // A language with no sibling is tried alone, and an unknown one as it is.
        XCTAssertEqual(AudioListening.languageCandidates(for: "ja-JP"), ["ja-JP"])
        XCTAssertEqual(AudioListening.languageCandidates(for: "ko-KR"), ["ko-KR"])
        XCTAssertEqual(AudioListening.languageCandidates(for: "xx-YY"), ["xx-YY"])
        for code in ["zh-CN", "zh-TW", "en-US", "ja-JP"] {
            let list = AudioListening.languageCandidates(for: code)
            XCTAssertEqual(Set(list).count, list.count, "no locale twice for \(code)")
        }
    }

    func testTraditionalCharactersHeardFitSimplifiedLyrics() throws {
        // A Taiwan model writes Traditional characters; the lyrics are Simplified. Both are compared in one script.
        let lines: [(time: Double, text: String)] = [
            (12, "银河绕过沉睡港湾"), (18, "灯笼漂向远方山岗"), (24, "风吹开了旧门窗"),
        ]
        let heard = "銀河繞過沉睡港灣".enumerated().map { CaptionWord(time: 14 + 0.4 * Double($0.offset), text: String($0.element)) }
        let found = try XCTUnwrap(FirstLineListening.find(lines: lines, heard: heard))
        XCTAssertEqual(found.offset, 2.0, accuracy: 0.6)
        XCTAssertEqual(found.line, 0)
    }
}
