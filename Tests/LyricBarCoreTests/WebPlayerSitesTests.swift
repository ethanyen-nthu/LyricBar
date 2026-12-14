// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class WebPlayerSitesTests: XCTestCase {
    func testTheMainMusicSitesAreKnown() {
        let names = WebPlayerSites.known.map(\.name)
        for wanted in ["Amazon Music", "TIDAL", "Deezer", "SoundCloud", "Apple Music", "Spotify", "KKBOX", "LINE MUSIC", "NetEase Cloud Music", "QQ Music", "Pandora", "Bandcamp", "Qobuz"] {
            XCTAssertTrue(names.contains(wanted), wanted)
        }
        XCTAssertEqual(Set(names).count, names.count, "a site is listed twice")
    }

    func testAmazonMusicHasOneAddressPerCountry() {
        let pieces = WebPlayerSites.addressPieces(extra: [])
        for address in ["music.amazon.com", "music.amazon.co.uk", "music.amazon.de", "music.amazon.co.jp"] {
            XCTAssertTrue(pieces.contains { address.contains($0) }, address)
        }
        XCTAssertEqual(WebPlayerSites.name(forHost: "music.amazon.co.jp"), "Amazon Music")
        XCTAssertEqual(WebPlayerSites.name(forHost: "listen.tidal.com"), "TIDAL")
        XCTAssertEqual(WebPlayerSites.name(forHost: "www.deezer.com"), "Deezer")
        XCTAssertEqual(WebPlayerSites.name(forHost: "play.kkbox.com"), "KKBOX")
    }

    func testAnUnknownSiteIsNamedByItsHost() {
        XCTAssertEqual(WebPlayerSites.name(forHost: "www.example.org"), "example.org")
        XCTAssertEqual(WebPlayerSites.name(forHost: "radio.example.org", extra: ["radio.example.org"]), "radio.example.org")
    }

    func testTypedAddressesAreCleaned() {
        XCTAssertEqual(WebPlayerSites.extraHosts(from: "music.example.com, https://www.Radio.Example.org/play?x=1\nfoo.bar"), ["music.example.com", "radio.example.org", "foo.bar"])
        // Nothing typed can become script or a quote.
        XCTAssertEqual(WebPlayerSites.extraHosts(from: "a\" or true or \"b.com"), ["b.com"])
        XCTAssertEqual(WebPlayerSites.extraHosts(from: "x.com\"; do shell script \"rm\""), ["x.com"])
        XCTAssertEqual(WebPlayerSites.extraHosts(from: "nodots, ab.c, music.example.com, music.example.com"), ["music.example.com"])
        XCTAssertEqual(WebPlayerSites.extraHosts(from: ""), [])
        XCTAssertEqual(WebPlayerSites.extraHosts(from: (0..<30).map { "site\($0).example.com" }.joined(separator: ",")).count, 12)
    }
}
