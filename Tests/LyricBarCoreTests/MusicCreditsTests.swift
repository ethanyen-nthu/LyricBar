// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class MusicCreditsTests: XCTestCase {
    private func rows(_ pairs: [(String, String)]) -> [MusicCredits.Row] {
        pairs.map { MusicCredits.Row(label: $0.0, value: $0.1) }
    }

    func testTheSongAndItsSingerAreFoundByTheirLabels() {
        let songs = MusicCredits.songs(in: [rows([("SONG", "Made Up Tune"), ("ARTIST", "Made Up Singer"), ("ALBUM", "Made Up Album"), ("LICENSES", "A Label")])])
        XCTAssertEqual(songs, [ShelfSong(title: "Made Up Tune", artist: "Made Up Singer")])
    }

    func testLabelsInOtherLanguagesAreRead() {
        XCTAssertEqual(MusicCredits.songs(in: [rows([("歌曲", "星河回响"), ("演出者", "林远"), ("專輯", "某专辑")])]),
                       [ShelfSong(title: "星河回响", artist: "林远")])
        XCTAssertEqual(MusicCredits.songs(in: [rows([("曲", "星空の下"), ("アーティスト", "某歌手"), ("アルバム", "某アルバム")])]),
                       [ShelfSong(title: "星空の下", artist: "某歌手")])
        XCTAssertEqual(MusicCredits.songs(in: [rows([("노래", "별빛"), ("아티스트", "어떤 가수")])]),
                       [ShelfSong(title: "별빛", artist: "어떤 가수")])
        XCTAssertEqual(MusicCredits.songs(in: [rows([("Canción:", "Luna de Prueba"), ("Artista", "Cantante Inventado")])]),
                       [ShelfSong(title: "Luna de Prueba", artist: "Cantante Inventado")])
    }

    func testALanguageNotKnownHereReadsTheFirstTwoRowsAsSongAndSinger() {
        let songs = MusicCredits.songs(in: [rows([("Nota", "Made Up Tune"), ("Cantor", "Made Up Singer"), ("Disco", "Made Up Album")])])
        XCTAssertEqual(songs, [ShelfSong(title: "Made Up Tune", artist: "Made Up Singer")])
    }

    func testARowThatSaysItIsSomethingElseIsNotTheSong() {
        XCTAssertTrue(MusicCredits.songs(in: [rows([("ARTIST", "Made Up Singer"), ("ALBUM", "Made Up Album")])]).isEmpty)
        XCTAssertTrue(MusicCredits.songs(in: [rows([("LICENSES", "A Label")])]).isEmpty)
        XCTAssertEqual(MusicCredits.songs(in: [rows([("SONG", "Made Up Tune"), ("ALBUM", "Made Up Album")])]),
                       [ShelfSong(title: "Made Up Tune", artist: "")])
    }

    func testEachLockupIsOneSongInTheOrderListed() {
        let songs = MusicCredits.songs(in: [
            rows([("SONG", "First Tune"), ("ARTIST", "One")]),
            rows([("SONG", ""), ("ARTIST", "Nobody")]),
            rows([("SONG", "Second Tune"), ("ARTIST", "Two")]),
        ])
        XCTAssertEqual(songs.map(\.title), ["First Tune", "Second Tune"])
    }

    func testCardsAndCreditsNameASongOnce() {
        let cards = [ShelfSong(title: "Made Up Tune (Radio Edit)", artist: "")]
        let credits = [ShelfSong(title: "Made Up Tune", artist: "Made Up Singer"), ShelfSong(title: "Other Tune", artist: "Two")]
        let merged = MusicCredits.merged(cards: cards, credits: credits)
        XCTAssertEqual(merged.map(\.title), ["Made Up Tune (Radio Edit)", "Other Tune"])
        XCTAssertEqual(merged.first?.artist, "Made Up Singer", "the credit gives the card its singer")
        XCTAssertEqual(MusicCredits.merged(cards: [], credits: credits).count, 2)
        XCTAssertEqual(MusicCredits.merged(cards: cards, credits: []), cards)
    }
}
