// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class LyricsVersionsTests: XCTestCase {
    func testOtherLyricsToCompareWithWhatIsSung() {
        func copy(_ id: Int, _ name: String, _ artist: String, words: String = "line", late: Double = 0, pause: Double = 0) -> LRCLIBRecord {
            let text = (0..<12).map { i -> String in
                let time = 10 + Double(i) * 5 + late + (i >= 5 ? pause : 0)
                return String(format: "[%02d:%05.2f]%@ number %d", Int(time) / 60, time.truncatingRemainder(dividingBy: 60), words, i)
            }.joined(separator: "\n")
            return LRCLIBRecord(id: id, trackName: name, artistName: artist, albumName: nil, duration: 200, plainLyrics: nil, syncedLyrics: text)
        }
        let used = copy(1, "Paper Boats", "One Singer")
        let found = LyricsVersions.toHear(insteadOf: used, names: ["Paper Boats"], among: [
            used, copy(2, "Paper Boats", "One Singer", late: 7), copy(3, "Paper Boats (Live)", "One Singer", pause: 20),
            copy(4, "Paper Boats", "Somebody Else", words: "other"), copy(5, "Paper Boats", "A Third", words: "other", late: 2),
            copy(6, "Silver Birds", "One Singer", words: "birds"), copy(7, "Paper Boats", "A Fourth", words: "single"),
        ])
        // The same words at the same pace say nothing new, and another song's name is another song.
        XCTAssertEqual(found.map(\.id), [3, 4, 7])
    }

    private func lrc(_ lines: [String]) -> String {
        lines.enumerated().map { i, text in String(format: "[%02d:%02d.00]%@", (10 + i * 5) / 60, (10 + i * 5) % 60, text) }.joined(separator: "\n")
    }

    private let cantoneseLines = [
        "總喜歡著你恤衫", "依偎於狹小空間", "曾簡單相處幾多晚", "悠長夜伴我漫談", "如今的歡笑已刪減", "同處卻無言難習慣", "各有繁忙裡", "獨個寂寞孤單",
    ]
    private let mandarinLines = [
        "還沒來得及習慣", "獨自入睡的不安", "你外套味道還沒散", "假裝你還在身旁", "牆上的合照剩一半", "你晾的衣服還沒乾", "桌上的晚餐還來不及吃完", "我的心你還沒還",
    ]

    private func record(_ id: Int, _ name: String, _ artist: String, _ seconds: Double, _ lines: [String], album: String = "") -> LRCLIBRecord {
        LRCLIBRecord(id: id, trackName: name, artistName: artist, albumName: album, duration: seconds, syncedLyrics: lrc(lines))
    }

    func testStatedLanguage() {
        XCTAssertEqual(LyricsVersions.stated(in: "甲乙丙丁Strangers (粵語版)"), .cantonese)
        XCTAssertEqual(LyricsVersions.stated(in: "甲乙丙丁 (国语版)"), .mandarin)
        XCTAssertEqual(LyricsVersions.stated(in: "Song (Cantonese Version)"), .cantonese)
        XCTAssertNil(LyricsVersions.stated(in: "甲乙丙丁Strangers"))
        XCTAssertNil(LyricsVersions.stated(in: "粵語 and 國語 in one title"), "both said, so neither")
    }

    func testSpokenCaptionLanguage() {
        XCTAssertEqual(LyricsVersions.variety(ofSpokenCaptionLanguage: "yue"), .cantonese)
        XCTAssertEqual(LyricsVersions.variety(ofSpokenCaptionLanguage: "zh-HK"), .cantonese)
        XCTAssertEqual(LyricsVersions.variety(ofSpokenCaptionLanguage: "zh-Hans"), .mandarin)
        XCTAssertNil(LyricsVersions.variety(ofSpokenCaptionLanguage: "en"))
    }

    func testSpokenCantoneseWordsNeedSeveralHits() {
        XCTAssertEqual(LyricsVersions.variety(ofLyrics: "佢嘅心唔係咁易變 我哋冇辦法"), .cantonese)
        XCTAssertNil(LyricsVersions.variety(ofLyrics: cantoneseLines.joined(separator: "\n")), "written Cantonese lyrics often show no spoken word")
    }

    func testTheTwoVersionsOfOneSongAreFoundAndTold() {
        let cantonese = record(1, "甲乙丙丁Strangers", "Jess Lee", 207, cantoneseLines, album: "甲乙丙丁Strangers")
        let sameWords = record(2, "甲乙丙丁Strangers", "Li Jiawei", 210, cantoneseLines)
        let labelled = record(3, "甲乙丙丁Strangers (粵語版)", "李佳薇", 210, cantoneseLines)
        let mandarin = record(4, "甲乙丙丁", "李佳薇", 210, mandarinLines, album: "甲乙丙丁Strangers")
        let mandarinCopy = record(5, "甲乙丙丁 (你我怎么两清)", "李佳薇", 211, mandarinLines)
        let unrelated = record(6, "Other Song", "李佳薇", 209, mandarinLines)
        let tooLong = record(7, "甲乙丙丁", "李佳薇", 330, mandarinLines)

        let versions = LyricsVersions.versions(
            of: cantonese,
            among: [sameWords, labelled, mandarin, mandarinCopy, unrelated, tooLong],
            duration: 210
        )
        XCTAssertEqual(versions.count, 2, "one Cantonese and one Mandarin version")
        XCTAssertEqual(versions[0].record.id, 2, "the one in use comes first, as its copy closest in length")
        XCTAssertEqual(versions[0].copies, 3)
        XCTAssertEqual(versions[0].variety, .cantonese, "a copy that says 粵語版 names the version")
        XCTAssertEqual(versions[0].firstLine, "總喜歡著你恤衫")
        XCTAssertEqual(versions[1].firstLine, "還沒來得及習慣")
        XCTAssertEqual(versions[1].copies, 2)
        XCTAssertNil(versions[1].variety)
    }

    func testNextVersionWrapsRound() {
        let a = record(1, "Song", "Artist", 200, cantoneseLines)
        let b = record(2, "Song", "Artist", 200, mandarinLines)
        let versions = LyricsVersions.versions(of: a, among: [b], duration: 200)
        XCTAssertEqual(LyricsVersions.next(after: a, in: versions)?.record.id, 2)
        XCTAssertEqual(LyricsVersions.next(after: b, in: versions)?.record.id, 1)
        XCTAssertNil(LyricsVersions.next(after: a, in: [versions[0]]))
    }

    func testTheVersionTheTitleNamesIsPreferred() {
        let cantonese = record(1, "Song", "Artist", 200, cantoneseLines, album: "Song (粵語版)")
        let mandarin = record(2, "Song", "Artist", 200, mandarinLines)
        let versions = LyricsVersions.versions(of: mandarin, among: [cantonese], duration: 200)
        XCTAssertEqual(LyricsVersions.preferred(.cantonese, current: mandarin, among: versions)?.record.id, 1)
        XCTAssertNil(LyricsVersions.preferred(.cantonese, current: cantonese, among: versions), "already the one asked for")
        XCTAssertEqual(LyricsVersions.preferred(.mandarin, current: cantonese, among: versions)?.record.id, 2, "the one that is not said to be Cantonese")
    }

    func testSearchNamesIncludeTheNameWithoutALatinTail() {
        let names = LyricsVersions.searchNames(for: "甲乙丙丁Strangers")
        XCTAssertTrue(names.contains("甲乙丙丁Strangers"))
        XCTAssertTrue(names.contains("甲乙丙丁"))
        XCTAssertEqual(LyricsVersions.searchNames(for: "Hello (feat. X)"), ["Hello (feat. X)", "Hello"])
    }

    func testLiveAndCoverTitlesAreRecognised() {
        XCTAssertTrue(YouTubeTitle.isPerformance("【纯享版】颜人中走心翻唱周兴哲《挚友》 低沉烟嗓深情"))
        XCTAssertTrue(YouTubeTitle.isPerformance("Adele - Hello (Live at the Royal Albert Hall)"))
        XCTAssertTrue(YouTubeTitle.isPerformance("Song cover by someone"))
        XCTAssertFalse(YouTubeTitle.isPerformance("Alive - Pearl Jam"), "'alive' is not 'live'")
        XCTAssertFalse(YouTubeTitle.isPerformance("周杰倫 - 七里香"))
    }

    func testALiveCoverOfAStudioSongIsAcceptedDespiteItsLength() {
        let video = YouTubeTitle.VideoText(title: "【纯享版】颜人中走心翻唱周兴哲《挚友》 低沉烟嗓深情“告白”触不到的恋人 #17号音乐仓库2", channel: "浙江卫视音乐频道 ZJSTV Music Channel")
        let studio = record(10, "摯友", "周興哲", 313, mandarinLines)
        XCTAssertNotNil(YouTubeTitle.score(studio, for: video, duration: 250), "a clip of a performance is not the studio length")
        XCTAssertNil(YouTubeTitle.score(studio, for: video, duration: 40), "far too short to be this song")
        let plain = YouTubeTitle.VideoText(title: "周興哲 摯友 Official MV", channel: "周興哲")
        XCTAssertNil(YouTubeTitle.score(studio, for: plain, duration: 250), "an ordinary video must still match the length")
    }
}
