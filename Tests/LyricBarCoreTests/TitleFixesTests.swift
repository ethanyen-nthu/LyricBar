import XCTest
@testable import LyricBarCore

/// Titles the live check against the lyric database showed the app reading wrongly.
final class TitleFixesTests: XCTestCase {
    private func parse(_ title: String, _ channel: String = "") -> YouTubeTitle.Guess {
        YouTubeTitle.parse(title: title, channel: channel)
    }

    private func record(_ name: String, _ artist: String, _ length: Double) -> LRCLIBRecord {
        LRCLIBRecord(id: 1, trackName: name, artistName: artist, albumName: nil, duration: length, plainLyrics: nil, syncedLyrics: "[00:01.00]one\n[00:05.00]two")
    }

    func testALabelBeforeTheTitleIsNotTheArtist() {
        let guess = parse("Lyrics | Alan Walker - Faded", "Lyric Studio")
        XCTAssertEqual(guess.title, "Faded")
        XCTAssertEqual(guess.artist, "Alan Walker")
        let official = parse("Official Video: Dua Lipa - Levitating", "Dua Lipa")
        XCTAssertEqual(official.title, "Levitating")
        XCTAssertEqual(official.artist, "Dua Lipa")
    }

    func testASongInQuotesAfterTheArtist() {
        let guess = parse("aespa 에스파 'Supernova' MV", "SMTOWN")
        XCTAssertEqual(guess.title, "Supernova")
        XCTAssertEqual(guess.artist, "aespa 에스파")
        let curly = parse("Rosalía “DESPECHÁ”", "Rosalía")
        XCTAssertEqual(curly.title, "DESPECHÁ")
        XCTAssertEqual(curly.artist, "Rosalía")
    }

    func testQuotesAndApostrophesInsideATitleAreLeftAlone() {
        XCTAssertEqual(parse("Artist - Song 'Remix'", "Artist").title, "Song 'Remix")
        XCTAssertEqual(parse("Don't Stop the Music", "Rihanna").title, "Don't Stop the Music")
    }

    func testSongByArtistWhenTheUploaderIsTheArtist() {
        let guess = parse("Anti-Hero by Taylor Swift", "Taylor Swift")
        XCTAssertEqual(guess.title, "Anti-Hero")
        XCTAssertEqual(guess.artist, "Taylor Swift")
        // "by" inside a title is not a split when the uploader is someone else.
        let stand = parse("Stand by Me", "Ben E. King")
        XCTAssertEqual(stand.title, "Stand by Me")
    }

    func testASideNoteIsDropped() {
        XCTAssertEqual(parse("NewJeans (뉴진스) 'Ditto' Official MV (side A)", "HYBE LABELS").title, "Ditto")
    }

    func testAnArtistThatIsOnlyTheTrackNameAgainDoesNotVouchForTheMatch() {
        // "=LOVE" by "=LOVE" is not the song in 魏如萱's video just because the word "love" is in its title.
        let video = YouTubeTitle.VideoText(title: "魏如萱 waa wei【你啊你啊 Oh my love】Official Music Video", channel: "魏如萱 waa wei")
        XCTAssertNil(YouTubeTitle.score(record("=LOVE", "=LOVE", 328), for: video, duration: 325))
        // A real match still counts.
        XCTAssertNotNil(YouTubeTitle.score(record("你啊你啊", "魏如萱", 325), for: video, duration: 325))
    }

    func testTheChineseWordsAloneAreTriedForAMixedTitle() {
        let q = TrackQuery(title: "七里香 Qi-Li-Xiang", artist: "周杰倫 Jay Chou", album: "", duration: 300).cjkHead()
        XCTAssertEqual(q?.title, "七里香")
        XCTAssertEqual(q?.artist, "周杰倫")
        XCTAssertEqual(TrackQuery(title: "日不落 Daylight Never Fades", artist: "Jolin Tsai 蔡依林", album: "", duration: 1).cjkHead()?.artist, "蔡依林")
        XCTAssertNil(TrackQuery(title: "Dynamite", artist: "BTS (방탄소년단)", album: "", duration: 1).cjkHead())
        XCTAssertNil(TrackQuery(title: "Pretender", artist: "Official髭男dism", album: "", duration: 1).cjkHead())
        XCTAssertNil(TrackQuery(title: "Blinding Lights", artist: "The Weeknd", album: "", duration: 1).cjkHead())
    }
}
