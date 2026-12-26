// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class YouTubeTitleTests: XCTestCase {
    private func parse(_ title: String, _ channel: String = "") -> YouTubeTitle.Guess {
        YouTubeTitle.parse(title: title, channel: channel)
    }

    func testArtistDashSongWithOfficialVideoNote() {
        let guess = parse("Taylor Swift - Anti-Hero (Official Music Video)", "Taylor Swift")
        XCTAssertEqual(guess.title, "Anti-Hero")
        XCTAssertEqual(guess.artist, "Taylor Swift")
    }

    func testChannelNameSettlesWhichSideIsTheArtist() {
        let guess = parse("Hello - Adele", "Adele")
        XCTAssertEqual(guess.title, "Hello")
        XCTAssertEqual(guess.artist, "Adele")
    }

    func testChineseTitleWithTheSongInBrackets() {
        let guess = parse("周杰倫 Jay Chou【七里香 Common Jasmine Orange】Official Music Video", "JVR Music")
        XCTAssertEqual(guess.title, "七里香 Common Jasmine Orange")
        XCTAssertEqual(guess.artist, "周杰倫 Jay Chou")
    }

    func testChineseProgrammeTitleWithTheSongInAngleBrackets() {
        let guess = parse("【纯享】薛之谦《租购》眼神传递故事 酣畅淋漓道尽矛盾与挣扎 | 音乐缘计划 | Melody Journey | iQIYI奇艺音悦台", "iQIYI奇艺音悦台")
        XCTAssertEqual(guess.title, "租购")
        XCTAssertEqual(guess.artist, "薛之谦")
        XCTAssertTrue(guess.splitFromTitle)
    }

    func testAngleBracketSongKeepsItsArtistWhateverFollows() {
        let live = parse("周杰伦《晴天》Live", "")
        XCTAssertEqual(live.title, "晴天")
        XCTAssertEqual(live.artist, "周杰伦")
        let dashed = parse("周杰倫 - 「七里香」 官方MV", "")
        XCTAssertEqual(dashed.title, "七里香")
        XCTAssertEqual(dashed.artist, "周杰倫")
    }

    func testABracketWithNothingBeforeItIsNotASong() {
        let guess = parse("《流浪地球》主题曲 | 某频道", "某频道")
        XCTAssertNotEqual(guess.artist, "")
        XCTAssertFalse(guess.title.isEmpty)
    }

    func testWhatFollowsABarAfterTheSongIsTheProgrammeNotTheTitle() {
        let guess = parse("薛之谦 - 租购 | 音乐缘计划 | iQIYI奇艺音悦台", "iQIYI奇艺音悦台")
        XCTAssertEqual(guess.title, "租购")
        XCTAssertEqual(guess.artist, "薛之谦")
    }

    func testQuotedSongAndMVLabel() {
        let guess = parse("BLACKPINK - 'How You Like That' M/V", "BLACKPINK")
        XCTAssertEqual(guess.title, "How You Like That")
        XCTAssertEqual(guess.artist, "BLACKPINK")
    }

    func testKeepsFeaturingButDropsUploadNotes() {
        let guess = parse("Song Name (feat. Someone) (Official Audio)", "Some Artist - Topic")
        XCTAssertEqual(guess.title, "Song Name (feat. Someone)")
        XCTAssertEqual(guess.artist, "Some Artist")
    }

    func testDropsEveryNoteBracketNotJustTheFirst() {
        let guess = parse("Dua Lipa - Levitating [4K] (Lyrics) 【HD】", "Dua Lipa")
        XCTAssertEqual(guess.title, "Levitating")
    }

    func testDoesNotCutWordsThatEndLikeALabel() {
        XCTAssertEqual(parse("Artist - Claudio", "Artist").title, "Claudio")
        XCTAssertEqual(parse("Artist - Video Games", "Artist").title, "Video Games")
    }

    func testChineseLabelsAtTheEndAndFront() {
        let guess = parse("【動態歌詞】周杰倫 - 七里香 高音質", "")
        XCTAssertEqual(guess.title, "七里香")
        XCTAssertEqual(guess.artist, "周杰倫")
    }

    func testNoSeparatorUsesTheChannelAsArtist() {
        let guess = parse("Lofi beats to relax to", "Chill Channel")
        XCTAssertEqual(guess.title, "Lofi beats to relax to")
        XCTAssertEqual(guess.artist, "Chill Channel")
        XCTAssertFalse(guess.splitFromTitle)
    }

    func testChannelNames() {
        XCTAssertEqual(YouTubeTitle.cleanChannel("Adele VEVO"), "Adele")
        XCTAssertEqual(YouTubeTitle.cleanChannel("Kenshi Yonezu - Topic"), "Kenshi Yonezu")
        XCTAssertEqual(YouTubeTitle.cleanChannel("Topic"), "Topic")
    }

    func testMusicBarTakesTheFirstArtistOfTheByline() {
        let song = YouTubeTitle.fromMusicBar(title: "Blinding Lights", byline: "The Weeknd • After Hours • 2020")
        XCTAssertEqual(song?.title, "Blinding Lights")
        XCTAssertEqual(song?.artist, "The Weeknd")
        let video = YouTubeTitle.fromMusicBar(title: "Blinding Lights (Official Video)", byline: "The Weeknd • 1.2B views • 10M likes")
        XCTAssertEqual(video?.title, "Blinding Lights")
        XCTAssertEqual(video?.artist, "The Weeknd")
        XCTAssertNil(YouTubeTitle.fromMusicBar(title: "", byline: "x"))
        // Only a song has an album and a year there.
        XCTAssertEqual(YouTubeTitle.musicBarAlbum(byline: "Some Singer • Some Album • 2020"), "Some Album")
        XCTAssertEqual(YouTubeTitle.musicBarAlbum(byline: "Some Singer • Guest • Some Album • 1999"), "Some Album")
        XCTAssertNil(YouTubeTitle.musicBarAlbum(byline: "Some Singer • 1.2B views • 10M likes"))
        XCTAssertNil(YouTubeTitle.musicBarAlbum(byline: "Some Singer • 2020"))
    }

    func testMusicBarOfAnUploadedCoverTakesTheNameInBrackets() {
        let cover = YouTubeTitle.fromMusicBar(title: "某歌手 翻唱《小紙船》【一句歌詞，那樣清晰...】♫Cover另一人", byline: "某歌手 • 1.2M views • 10K likes")
        XCTAssertEqual(cover?.title, "小紙船")
        XCTAssertEqual(cover?.artist, "某歌手")
        // A bracket that only adds to the name, and a release, keep their names.
        XCTAssertEqual(YouTubeTitle.fromMusicBar(title: "小紙船【一句歌詞】", byline: "某歌手 • 9 views")?.title, "小紙船【一句歌詞】")
        XCTAssertEqual(YouTubeTitle.fromMusicBar(title: "歌「小紙船」", byline: "某歌手 • 某專輯 • 2020")?.title, "歌「小紙船」")
    }

    /// The player bar of real YouTube Music pages, saved on 14 December 2026.
    func testMusicBarOfRealPages() {
        let pages: [(title: String, byline: String, song: String, artist: String)] = [
            ("Blinding Lights", "The Weeknd • Blinding Lights • 2019", "Blinding Lights", "The Weeknd"),
            ("晴天", "周杰倫 • 葉惠美 • 2003", "晴天", "周杰倫"),
            ("夜に駆ける", "YOASOBI • 夜に駆ける • 2019", "夜に駆ける", "YOASOBI"),
            ("Dynamite", "BTS • BE • 2020", "Dynamite", "BTS"),
            ("Physical", "Dua Lipa • Future Nostalgia • 2020", "Physical", "Dua Lipa"),
            ("Blinding Lights (Official Video)", "The Weeknd • 1B views • 11M likes", "Blinding Lights", "The Weeknd"),
        ]
        for page in pages {
            let guess = YouTubeTitle.fromMusicBar(title: page.title, byline: page.byline)
            XCTAssertEqual(guess?.title, page.song, page.title)
            XCTAssertEqual(guess?.artist, page.artist, page.title)
        }
    }

    /// A clip whose title has the artist and the song run together and whose byline names the uploader.
    func testMusicBarOfAClipKeepsTheUploaderAsTheArtistButOffersTheTitleToo() {
        let title = "The Weeknd   Blinding Lights Live On The 2020 MTV VMAs"
        let guess = YouTubeTitle.fromMusicBar(title: title, byline: "Raising Bass • 27 views • 1 like")
        XCTAssertEqual(guess?.artist, "Raising Bass")
        let texts = YouTubeTitle.searchTexts(.init(title: title, channel: "Raising Bass"))
        XCTAssertTrue(texts.contains("Blinding Lights"), "the song's name is searched for as a whole, not only word by word: \(texts)")
        XCTAssertTrue(YouTubeTitle.isPerformance(title), "a live clip is recognised as a performance")
    }
}

final class YouTubeCaptionTests: XCTestCase {
    private func cue(_ start: Double, _ end: Double, _ text: String) -> CaptionCue {
        CaptionCue(start: start, end: end, text: text)
    }

    func testPicksTheWrittenTrackInTheLanguageOfTheAudio() {
        let tracks = [
            CaptionTrack(languageCode: "en", isAutoGenerated: false),
            CaptionTrack(languageCode: "ja", isAutoGenerated: false),
            CaptionTrack(languageCode: "ja", isAutoGenerated: true),
        ]
        XCTAssertEqual(YouTubeCaptions.pick(tracks), 1)
    }

    func testAWrittenTranslationAloneIsNotTheLyrics() {
        let tracks = [
            CaptionTrack(languageCode: "en", isAutoGenerated: false),
            CaptionTrack(languageCode: "ja", isAutoGenerated: true),
        ]
        XCTAssertNil(YouTubeCaptions.pick(tracks))
    }

    func testOnlyAutomaticCaptionsAreNeverUsed() {
        XCTAssertNil(YouTubeCaptions.pick([CaptionTrack(languageCode: "en", isAutoGenerated: true)]))
        XCTAssertNil(YouTubeCaptions.pick([]))
    }

    func testASingleWrittenTrackIsTakenAndSeveralAreNotGuessedBetween() {
        XCTAssertEqual(YouTubeCaptions.pick([CaptionTrack(languageCode: "en", isAutoGenerated: false)]), 0)
        XCTAssertNil(YouTubeCaptions.pick([
            CaptionTrack(languageCode: "en", isAutoGenerated: false),
            CaptionTrack(languageCode: "fr", isAutoGenerated: false),
        ]))
    }

    func testALoneEnglishTrackOnASongWithAChineseTitleIsATranslation() {
        let english = [CaptionTrack(languageCode: "en", isAutoGenerated: false)]
        XCTAssertNil(YouTubeCaptions.pick(english, songText: "周杰倫 Jay Chou【龍捲風 Tornado】-Official Music Video 周杰倫 Jay Chou"))
        XCTAssertEqual(YouTubeCaptions.pick(english, songText: "Billie Eilish - bad guy (Official Video)"), 0)
        XCTAssertEqual(YouTubeCaptions.pick(english), 0)
    }

    func testALoneTrackInTheLanguageOfTheTitleIsTaken() {
        XCTAssertEqual(YouTubeCaptions.pick([CaptionTrack(languageCode: "zh-Hant", isAutoGenerated: false)], songText: "周杰倫 退後"), 0)
        XCTAssertEqual(YouTubeCaptions.pick([CaptionTrack(languageCode: "ja", isAutoGenerated: false)], songText: "YOASOBI「夜に駆ける」"), 0)
        XCTAssertEqual(YouTubeCaptions.pick([CaptionTrack(languageCode: "ko", isAutoGenerated: false)], songText: "방탄소년단 봄날"), 0)
        // Japanese writing with kana is Japanese, not Chinese; Korean writing is Korean.
        XCTAssertNil(YouTubeCaptions.pick([CaptionTrack(languageCode: "zh-Hans", isAutoGenerated: false)], songText: "YOASOBI「夜に駆ける」"))
        XCTAssertNil(YouTubeCaptions.pick([CaptionTrack(languageCode: "ja", isAutoGenerated: false)], songText: "방탄소년단 봄날"))
    }

    func testAnAutomaticTrackStillDecidesTheLanguageOfTheAudio() {
        // The audio's language comes from YouTube's own track, whatever the title looks like.
        let tracks = [CaptionTrack(languageCode: "en", isAutoGenerated: false), CaptionTrack(languageCode: "en", isAutoGenerated: true)]
        XCTAssertEqual(YouTubeCaptions.pick(tracks, songText: "周杰倫 Tornado"), 0)
    }

    func testCaptionLinesInAnotherScriptThanTheTitleAreATranslation() {
        let english = ["I am the whirlwind that carries you away", "Please do not leave me here in the storm", "Every road I walked led back to you"]
        XCTAssertTrue(YouTubeCaptions.isLikelyTranslation(english, songText: "周杰倫 龍捲風"))
        XCTAssertFalse(YouTubeCaptions.isLikelyTranslation(english, songText: "Jay Chou Tornado"))
        XCTAssertFalse(YouTubeCaptions.isLikelyTranslation(["我不要再想你", "不能再這樣下去", "沒有你的日子裡我學會獨自面對所有的一切"], songText: "周杰倫 龍捲風"))
        XCTAssertFalse(YouTubeCaptions.isLikelyTranslation(["Oh oh"], songText: "周杰倫 龍捲風"), "too little text to say")
    }

    func testScriptVariantsOfOneLanguageMatch() {
        let tracks = [
            CaptionTrack(languageCode: "zh-Hant", isAutoGenerated: false),
            CaptionTrack(languageCode: "zh-TW", isAutoGenerated: true),
        ]
        XCTAssertEqual(YouTubeCaptions.pick(tracks), 0)
    }

    func testParsesTheJSON3FileAndSkipsEventsWithoutWords() {
        let json = """
        {"wireMagic":"pb3","events":[
          {"tStartMs":0,"dDurationMs":1000},
          {"tStartMs":12340,"dDurationMs":2500,"segs":[{"utf8":"Hello "},{"utf8":"world"}]},
          {"tStartMs":9000,"dDurationMs":1000,"segs":[{"utf8":"\\n"}]},
          {"tStartMs":5000,"dDurationMs":2000,"segs":[{"utf8":"First"}]}
        ]}
        """
        let cues = YouTubeCaptions.parse(json3: json)
        XCTAssertEqual(cues.map(\.text), ["First", "Hello world"])
        XCTAssertEqual(cues[1].start, 12.34, accuracy: 0.001)
        XCTAssertEqual(cues[1].end, 14.84, accuracy: 0.001)
        XCTAssertTrue(YouTubeCaptions.parse(json3: "").isEmpty)
        XCTAssertTrue(YouTubeCaptions.parse(json3: "not json").isEmpty)
    }

    func testLRCHasATimedLinePerCaptionAndABlankAfterALongPause() {
        let cues = [cue(10, 12, "First line"), cue(12.5, 15, "Second line"), cue(30, 33, "After the break")]
        let lrc = YouTubeCaptions.lrc(from: cues)
        XCTAssertEqual(lrc.split(separator: "\n").map(String.init), [
            "[00:10.00]First line",
            "[00:12.50]Second line",
            "[00:15.00]",
            "[00:30.00]After the break",
            "[00:33.00]",
        ])
        let parsed = LRC.parse(lrc)
        XCTAssertEqual(parsed.map(\.text), ["First line", "Second line", "", "After the break", ""])
        XCTAssertEqual(parsed[3].time, 30, accuracy: 0.001)
    }

    func testATwoLineCaptionSplitsItsTimeByLength() {
        let lrc = YouTubeCaptions.lrc(from: [cue(60, 66, "short\nlonger line"), cue(66, 68, "x")])
        let parsed = LRC.parse(lrc)
        XCTAssertEqual(parsed.map(\.text).prefix(3), ["short", "longer line", "x"])
        XCTAssertEqual(parsed[0].time, 60, accuracy: 0.001)
        XCTAssertGreaterThan(parsed[1].time, 61)
        XCTAssertLessThan(parsed[1].time, 64)
    }

    func testCleansTagsNotesAndSpeakerDashes() {
        XCTAssertEqual(YouTubeCaptions.lines(of: "[Music]"), [])
        XCTAssertEqual(YouTubeCaptions.lines(of: "♪ Hello there ♪"), ["Hello there"])
        XCTAssertEqual(YouTubeCaptions.lines(of: "- Hi"), ["Hi"])
        XCTAssertEqual(YouTubeCaptions.lines(of: ">> Hey"), ["Hey"])
        XCTAssertEqual(YouTubeCaptions.lines(of: "<i>Hey</i>"), ["Hey"])
        XCTAssertEqual(YouTubeCaptions.lines(of: "(Oh yeah)"), ["(Oh yeah)"])
        XCTAssertEqual(YouTubeCaptions.lines(of: "（音樂）"), [])
    }

    func testMusicOnlyCaptionsLeaveNoLinesAndNoBlankLines() {
        let lrc = YouTubeCaptions.lrc(from: [cue(0, 5, "[Music]"), cue(10, 12, "Words"), cue(12, 14, "More")])
        XCTAssertEqual(LRC.parse(lrc).map(\.text), ["Words", "More", ""])
    }

    func testUsableNeedsEnoughLinesSpreadOverTheSong() {
        let many = (0..<10).map { cue(Double($0) * 20 + 10, Double($0) * 20 + 14, "Line \($0)") }
        XCTAssertTrue(YouTubeCaptions.isUsable(many, duration: 240))
        XCTAssertFalse(YouTubeCaptions.isUsable(Array(many.prefix(3)), duration: 240))
        let squeezed = (0..<10).map { cue(Double($0), Double($0) + 0.8, "Line \($0)") }
        XCTAssertFalse(YouTubeCaptions.isUsable(squeezed, duration: 240))
        XCTAssertTrue(YouTubeCaptions.isUsable(squeezed, duration: 0))
    }

    func testOnlyCaptionsMarkedWithNotesAreTakenForLyrics() {
        let dialogue = (0..<20).map { cue(Double($0) * 5, Double($0) * 5 + 3, "Spoken line \($0)") }
        XCTAssertTrue(YouTubeCaptions.lyricCues(dialogue).isEmpty)
        XCTAssertTrue(YouTubeCaptions.songLines(dialogue, isMusic: false).isEmpty, "a talk's words are not lyrics")
        XCTAssertEqual(YouTubeCaptions.songLines(dialogue, isMusic: true).count, 20, "an artist's plain captions in the Music category are kept whole")
    }

    func testNoteMarkedCaptionsKeepSplitLinesAndDropTheSpokenOpening() {
        var cues = [
            cue(5, 8, "- I just got here, and I think\nI'm losing signal already."),
            cue(9, 11, "(door creaking)"),
        ]
        // Lines marked with notes, some split over two captions, 12 of them.
        for i in 0..<12 {
            let start = 20 + Double(i) * 10
            if i % 2 == 0 {
                cues.append(cue(start, start + 4, "♪ Whole line \(i) ♪"))
            } else {
                cues.append(cue(start, start + 2, "♪ First half \(i)"))
                cues.append(cue(start + 2, start + 4, "second half \(i) ♪"))
            }
        }
        cues.append(cue(150, 153, "(somber music)"))
        let sung = YouTubeCaptions.lyricCues(cues)
        XCTAssertEqual(sung.count, 12 + 6)
        XCTAssertFalse(sung.contains { $0.text.contains("signal") || $0.text.contains("door") || $0.text.contains("somber") })
        XCTAssertTrue(sung.contains { $0.text == "second half 1 ♪" })
        XCTAssertEqual(YouTubeCaptions.songLines(cues, isMusic: false).count, 18)
        XCTAssertEqual(YouTubeCaptions.songLines(cues, isMusic: true).count, 18, "notes win over the Music category")
        XCTAssertTrue(YouTubeCaptions.isUsable(sung, duration: 200))
        let lrc = YouTubeCaptions.lrc(from: sung)
        XCTAssertTrue(lrc.contains("[00:20.00]Whole line 0"), lrc)
        XCTAssertTrue(lrc.contains("First half 1"), lrc)
        XCTAssertFalse(lrc.contains("♪"), lrc)
        XCTAssertFalse(lrc.contains("signal"), lrc)
    }

    func testFewNoteMarksAreNotLyrics() {
        var cues = (0..<20).map { cue(Double($0) * 5, Double($0) * 5 + 3, "Spoken line \($0)") }
        cues.append(cue(200, 203, "♪ one ♪"))
        cues.append(cue(210, 213, "♪ two ♪"))
        XCTAssertTrue(YouTubeCaptions.lyricCues(cues).isEmpty)
    }

    func testImportedCaptionLyricsAreTimedLyrics() {
        let cues = (0..<9).map { cue(Double($0) * 10 + 5, Double($0) * 10 + 8, "Line \($0)") }
        let record = LyricsImport.record(fromFile: YouTubeCaptions.lrc(from: cues), title: "T", artist: "A", album: "", duration: 100)
        XCTAssertEqual(record?.hasSynced, true)
    }
}

// MARK: - Reading a title by what the lyric database holds

private final class SearchLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    func add(_ entry: String) { lock.lock(); entries.append(entry); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return entries }
}

private struct VideoStubSource: LyricsSource {
    var log = SearchLog()
    var answer: @Sendable (_ title: String?, _ artist: String?, _ text: String?) throws -> [LRCLIBRecord]

    func get(_ q: TrackQuery) async throws -> LRCLIBRecord? { nil }

    func search(title: String?, artist: String?, query: String?) async throws -> [LRCLIBRecord] {
        log.add("\(title ?? "-")|\(artist ?? "-")|\(query ?? "-")")
        return try answer(title, artist, query)
    }
}

private func timedRecord(_ id: Int, _ name: String, _ artist: String, _ length: Double) -> LRCLIBRecord {
    LRCLIBRecord(id: id, trackName: name, artistName: artist, albumName: nil, duration: length, plainLyrics: nil, syncedLyrics: "[00:01.00]one\n[00:05.00]two")
}

final class YouTubeVideoLookupTests: XCTestCase {
    private let programme = YouTubeTitle.VideoText(
        title: "【纯享】薛之谦《租购》眼神传递故事 酣畅淋漓道尽矛盾与挣扎 | 音乐缘计划 | Melody Journey | iQIYI奇艺音悦台",
        channel: "iQIYI奇艺音悦台")

    func testEveryNeighbouringPairOfPiecesIsOneReadingInBothOrders() {
        let video = YouTubeTitle.VideoText(title: "Midnight Rain | Taylor Swift | Studio Session", channel: "Studio Sessions TV")
        let list = YouTubeTitle.candidates(video)
        XCTAssertTrue(list.contains { $0.title == "Midnight Rain" && $0.artist == "Taylor Swift" })
        XCTAssertTrue(list.contains { $0.title == "Taylor Swift" && $0.artist == "Midnight Rain" })
        XCTAssertTrue(list.contains { $0.title == "Midnight Rain" && $0.artist == "Studio Sessions TV" })
    }

    func testTheUsualReadingComesFirstAndNothingIsListedTwice() {
        let video = YouTubeTitle.VideoText(title: "Taylor Swift - Anti-Hero (Official Music Video)", channel: "Taylor Swift")
        let list = YouTubeTitle.candidates(video)
        XCTAssertEqual(list.first, YouTubeTitle.parse(title: video.title, channel: video.channel))
        let keys = list.map { "\($0.title.lowercased())|\($0.artist.lowercased())" }
        XCTAssertEqual(keys.count, Set(keys).count)
        XCTAssertLessThanOrEqual(list.count, 10)
    }

    func testAnArtistAndSongWithNoSeparatorAreSplitAfterTheFirstWord() {
        let video = YouTubeTitle.VideoText(title: "Adele Hello live", channel: "Some Channel")
        let list = YouTubeTitle.candidates(video)
        XCTAssertTrue(list.contains { $0.artist == "Adele" && $0.title == "Hello live" })
    }

    func testBracketedWordsAreSearchedFirstThenTheRestOfTheFirstPiece() {
        let texts = YouTubeTitle.searchTexts(programme)
        XCTAssertEqual(texts.first, "租购")
        XCTAssertTrue(texts.contains("薛之谦"))
        XCTAssertTrue(texts.contains("音乐缘计划"))
        XCTAssertFalse(texts.contains("iQIYI奇艺音悦台"), "the channel is not a song")
    }

    func testWordRunsAreOnlyMadeFromTitlesWrittenWithSpaces() {
        let latin = YouTubeTitle.searchTexts(.init(title: "Dua Lipa Levitating from Future Nostalgia", channel: "Some Channel"))
        XCTAssertTrue(latin.contains("Dua Lipa"), "\(latin)")
        XCTAssertFalse(latin.contains("from Future"), "a run does not start with a small word: \(latin)")
        let short = YouTubeTitle.searchTexts(.init(title: "Adele Hello live", channel: "Some Channel"))
        XCTAssertFalse(short.contains("Adele Hello"), "three words are searched one by one: \(short)")
        XCTAssertTrue(YouTubeTitle.wordRuns(in: "周杰倫 晴天 現場 版 完整").isEmpty, "Chinese is not cut at spaces")
    }

    func testACopyWhoseLinesRunPastItsOwnLengthIsNotTrusted() {
        let video = YouTubeTitle.VideoText(title: "The Weeknd Blinding Lights Official Video", channel: "The Weeknd")
        func copy(_ length: Double) -> LRCLIBRecord {
            LRCLIBRecord(id: 5, trackName: "Blinding Lights", artistName: "The Weeknd", albumName: nil, duration: length, plainLyrics: nil,
                         syncedLyrics: "[00:13.00]one\n[03:15.00]two")
        }
        XCTAssertNotNil(YouTubeTitle.score(copy(200), for: video, duration: 200), "lines that end inside the song's length are fine")
        XCTAssertNil(YouTubeTitle.score(copy(110), for: video, duration: 110), "a copy said to be 110 s long whose lines run to 195 s is not trusted")
    }

    func testARecordWhoseNameStandsInTheTitleAndWhoseLengthAgreesFits() {
        let record = timedRecord(1, "租購", "薛之謙", 250)
        XCTAssertNotNil(YouTubeTitle.score(record, for: programme, duration: 252))
        XCTAssertNotNil(YouTubeTitle.score(record, for: programme, duration: 260), "a stage clip is not the studio length, and the words are the same")
        let ordinary = YouTubeTitle.VideoText(title: "薛之谦《租购》官方MV", channel: "薛之谦")
        XCTAssertNil(YouTubeTitle.score(record, for: ordinary, duration: 260), "an ordinary video of a different length is a different recording")
    }

    func testAnotherSongOrAWordInsideTheTitleDoesNotFit() {
        XCTAssertNil(YouTubeTitle.score(timedRecord(2, "Another Song", "薛之谦", 250), for: programme, duration: 250))
        let video = YouTubeTitle.VideoText(title: "Pick it up now", channel: "Someone")
        XCTAssertNil(YouTubeTitle.score(timedRecord(3, "Up", "Band", 200), for: video, duration: 200))
        let plain = LRCLIBRecord(id: 4, trackName: "Pick it up now", artistName: "Band", albumName: nil, duration: 200, plainLyrics: "words", syncedLyrics: nil)
        XCTAssertNil(YouTubeTitle.score(plain, for: video, duration: 200), "untimed text would be shown against the wrong moments")
    }

    func testAShortNameNeedsItsArtistInTheTitleOrTheChannel() {
        let video = YouTubeTitle.VideoText(title: "Night Walk (Live)", channel: "Studio")
        XCTAssertNil(YouTubeTitle.score(timedRecord(5, "Night", "Band", 200), for: video, duration: 200))
        let named = YouTubeTitle.VideoText(title: "Band - Night (Live)", channel: "Studio")
        XCTAssertNotNil(YouTubeTitle.score(timedRecord(5, "Night", "Band", 200), for: named, duration: 200))
    }

    func testTheLongerNameWinsOverAWordInsideIt() {
        let video = YouTubeTitle.VideoText(title: "The Beatles - Hello Goodbye", channel: "The Beatles")
        let short = YouTubeTitle.score(timedRecord(6, "Hello", "The Beatles", 200), for: video, duration: 200)!
        let long = YouTubeTitle.score(timedRecord(7, "Hello Goodbye", "The Beatles", 200), for: video, duration: 200)!
        XCTAssertLessThan(long, short)
    }

    func testTheSongIsFoundWhereverItsNameStandsInTheTitle() async throws {
        let source = VideoStubSource { _, _, text in
            text == "租购" ? [timedRecord(10, "Not It", "Other", 250), timedRecord(11, "租購", "薛之謙", 250)] : []
        }
        let result = try await LyricsProvider(client: source).lookupVideo(programme, duration: 251)
        XCTAssertEqual(result.record?.id, 11)
        XCTAssertNil(result.failure)
        XCTAssertTrue(result.trace.contains { $0.contains("found by the song's name") })
    }

    func testNothingFittingIsNotFoundAndNotAnError() async throws {
        let source = VideoStubSource { _, _, _ in [timedRecord(12, "Another Song", "Other", 251)] }
        let result = try await LyricsProvider(client: source).lookupVideo(programme, duration: 251)
        XCTAssertNil(result.record)
        XCTAssertNil(result.failure)
    }

    func testReadingsAlreadyTriedAreNotSearchedAgain() async throws {
        let source = VideoStubSource { _, _, _ in [] }
        let video = YouTubeTitle.VideoText(title: "Taylor Swift - Anti-Hero", channel: "Taylor Swift")
        let tried = TrackQuery(title: "Anti-Hero", artist: "Taylor Swift", album: "", duration: 200)
        _ = try await LyricsProvider(client: source).lookupVideo(video, duration: 200, tried: [tried])
        XCTAssertFalse(source.log.all.contains("Anti-Hero|Taylor Swift|-"), "\(source.log.all)")
    }

    func testTwoFailedRequestsEndTheSearchWithAFailure() async throws {
        struct Down: Error {}
        let source = VideoStubSource { _, _, _ in throw Down() }
        let result = try await LyricsProvider(client: source).lookupVideo(programme, duration: 251)
        XCTAssertNil(result.record)
        XCTAssertNotNil(result.failure)
        XCTAssertEqual(source.log.all.count, 2)
    }
}

final class PlaybackSourcePickTests: XCTestCase {
    func testWhateverIsPlayingWinsAndTheMusicAppComesFirst() {
        XCTAssertEqual(PlaybackSourcePick.pick(musicPlaying: true, browserPlaying: true), .music)
        XCTAssertEqual(PlaybackSourcePick.pick(musicPlaying: false, browserPlaying: true), .browser)
        XCTAssertEqual(PlaybackSourcePick.pick(musicPlaying: nil, browserPlaying: true), .browser)
        XCTAssertEqual(PlaybackSourcePick.pick(musicPlaying: true, browserPlaying: nil), .music)
    }

    func testWithNothingPlayingThePausedOneIsShown() {
        XCTAssertEqual(PlaybackSourcePick.pick(musicPlaying: false, browserPlaying: false), .music)
        XCTAssertEqual(PlaybackSourcePick.pick(musicPlaying: nil, browserPlaying: false), .browser)
        XCTAssertEqual(PlaybackSourcePick.pick(musicPlaying: nil, browserPlaying: nil), .none)
        // Both paused: the one that played last stays up.
        XCTAssertEqual(PlaybackSourcePick.pick(musicPlaying: false, browserPlaying: false, lastPlayed: .browser), .browser)
        XCTAssertEqual(PlaybackSourcePick.pick(musicPlaying: false, browserPlaying: false, lastPlayed: .music), .music)
        XCTAssertEqual(PlaybackSourcePick.pick(musicPlaying: false, browserPlaying: nil, lastPlayed: .browser), .music, "the video is gone: fall back to what is left")
        XCTAssertEqual(PlaybackSourcePick.pick(musicPlaying: true, browserPlaying: false, lastPlayed: .browser), .music, "playing still wins")
    }
}

// MARK: - Lining lyrics up with a video's captions

final class LyricAlignmentTests: XCTestCase {
    private let sung = [
        "midnight skyline burning bright", "carry every secret downtown", "whisper through the broken window",
        "silver thunder rolling slowly", "paper airplane crashing softly", "velvet shadows dancing backwards",
        "golden whiskey melting sunrise", "lantern shadows chasing heartbeats", "crimson oceans swallowing planets",
        "marble staircase leading nowhere", "tangled wires humming lullabies", "frozen carousel spinning forever",
        "thirsty rivers searching mountains", "restless engines dreaming highways"
    ]

    private func timed(_ texts: [String], start: Double = 12, gap: Double = 7) -> [(time: Double, text: String)] {
        texts.enumerated().map { (time: start + Double($0.offset) * gap, text: $0.element) }
    }

    /// What the captions would say if the video ran `shift` seconds ahead of the lyrics.
    private func heard(_ lines: [(time: Double, text: String)], shift: Double, skipEvery: Int = 0) -> [CaptionWord] {
        var out: [CaptionWord] = []
        for (index, line) in lines.enumerated() where skipEvery == 0 || index % skipEvery != 0 {
            for (k, word) in line.text.split(separator: " ").enumerated() {
                out.append(CaptionWord(time: line.time + shift + Double(k) * 0.5, text: String(word)))
            }
        }
        return out
    }

    func testAnIntroShowsUpAsTheShift() throws {
        let lines = timed(sung)
        let estimate = try XCTUnwrap(LyricAlignment.estimate(lines: lines, words: heard(lines, shift: 8)))
        XCTAssertEqual(estimate.offset, 8, accuracy: 0.6)
        XCTAssertGreaterThanOrEqual(estimate.agreeing, 10)
        XCTAssertTrue(estimate.isWorthApplying)
    }

    func testItSurvivesCaptionsThatMissEveryThirdLine() throws {
        let lines = timed(sung)
        let estimate = try XCTUnwrap(LyricAlignment.estimate(lines: lines, words: heard(lines, shift: 5.5, skipEvery: 3)))
        XCTAssertEqual(estimate.offset, 5.5, accuracy: 0.6)
    }

    func testCaptionsThatStartEarlierGiveANegativeShift() throws {
        let lines = timed(sung)
        let estimate = try XCTUnwrap(LyricAlignment.estimate(lines: lines, words: heard(lines, shift: -4)))
        XCTAssertEqual(estimate.offset, -4, accuracy: 0.6)
        XCTAssertTrue(estimate.isWorthApplying)
    }

    func testLyricsThatAlreadyLineUpAreLeftAlone() throws {
        let lines = timed(sung)
        let estimate = try XCTUnwrap(LyricAlignment.estimate(lines: lines, words: heard(lines, shift: 0.3)))
        XCTAssertFalse(estimate.isWorthApplying)
    }

    func testCaptionsAboutSomethingElseSayNothing() {
        let lines = timed(sung)
        let other = ["welcome back everybody today we are cooking pasta", "first boil water then add salt generously",
                     "stir occasionally while chopping garlic onions", "finally serve immediately with parmesan cheese"]
        let words = other.enumerated().flatMap { i, text in
            text.split(separator: " ").enumerated().map { CaptionWord(time: Double(i) * 9 + Double($0.offset) * 0.6, text: String($0.element)) }
        }
        XCTAssertNil(LyricAlignment.estimate(lines: lines, words: words))
    }

    func testACaptionFileWithTooFewWordsSaysNothing() {
        let lines = timed(sung)
        XCTAssertNil(LyricAlignment.estimate(lines: lines, words: [CaptionWord(time: 3, text: "midnight skyline")]))
    }

    func testARepeatedChorusDoesNotPullTheShiftToAnotherVerse() throws {
        let chorus = Array(sung[4...6])
        let texts = Array(sung[0...3]) + chorus + Array(sung[7...10]) + chorus + chorus
        let lines = timed(texts)
        let estimate = try XCTUnwrap(LyricAlignment.estimate(lines: lines, words: heard(lines, shift: 5)))
        XCTAssertEqual(estimate.offset, 5, accuracy: 0.8)
    }

    func testTraditionalLyricsMatchSimplifiedCaptions() throws {
        let traditional = ["我們穿越黑夜尋找星光", "遠方的山川還在呼喚", "夢想像風一樣飄向天空", "海浪輕輕拍打著沙灘",
                           "城市的燈火映照歸途", "時間悄悄流過窗前", "回憶在雨中慢慢發芽", "紙飛機飛向遠處的雲"]
        let lines = timed(traditional)
        var words: [CaptionWord] = []
        for line in lines {
            let simplified = ChineseScript.convert(line.text, .toSimplified)
            let chars = Array(simplified)
            var k = 0
            var i = 0
            while i < chars.count {
                let chunk = String(chars[i..<min(i + 2, chars.count)])
                words.append(CaptionWord(time: line.time + 6 + Double(k) * 0.5, text: chunk))
                i += 2
                k += 1
            }
        }
        let estimate = try XCTUnwrap(LyricAlignment.estimate(lines: lines, words: words))
        XCTAssertEqual(estimate.offset, 6, accuracy: 0.8)
    }

    func testTokensDropAccentsApostrophesAndAdLibs() {
        XCTAssertEqual(LyricAlignment.tokens("Don't stop believin'"), ["dont", "stop", "believin"])
        XCTAssertEqual(LyricAlignment.tokens("Café, déjà vu!"), ["cafe", "deja", "vu"])
        XCTAssertEqual(LyricAlignment.tokens("a I o"), [])
    }

    func testWordsComeOutOfAnAutomaticCaptionFileWithTheirOwnTimes() {
        let json = """
        {"events":[{"tStartMs":1000,"dDurationMs":3000,"segs":[{"utf8":"hello"},{"utf8":" there","tOffsetMs":400},{"utf8":" friend","tOffsetMs":900}]},
                   {"tStartMs":5000,"segs":[{"utf8":"\\n"}]},
                   {"tStartMs":6000,"segs":[{"utf8":"again"}]}]}
        """
        let words = YouTubeCaptions.words(json3: json)
        XCTAssertEqual(words.map(\.text), ["hello", " there", " friend", "again"])
        XCTAssertEqual(words.map(\.time), [1.0, 1.4, 1.9, 6.0])
    }
}
