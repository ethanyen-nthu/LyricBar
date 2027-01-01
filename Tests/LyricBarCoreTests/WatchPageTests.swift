// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class WatchPageTests: XCTestCase {
    private let data = #"""
    {"contents":{"a":[{"secondary":{"attributedDescription":{"content":"My mix\n0:00 Aster - Paper Moon\n3:07 Bay - Low Tide"}}}]},
    "playerOverlays":{"bar":{"markersMap":[{"key":"HEATSEEKER","value":{}},{"key":"DESCRIPTION_CHAPTERS","value":{"chapters":[
    {"chapterRenderer":{"title":{"simpleText":"Paper Moon"},"timeRangeStartMillis":0}},
    {"chapterRenderer":{"title":{"runs":[{"text":"Low"},{"text":" Tide"}]},"timeRangeStartMillis":187000}},
    {"chapterRenderer":{"title":{"simpleText":"Night Ferry"},"timeRangeStartMillis":3700000}}]}}]}}}
    """#

    func testThePageOfAVideo() throws {
        let html = "<html>\"videoDetails\":{\"videoId\":\"other123\",\"shortDescription\":\"not this\"} \"videoDetails\":{\"videoId\":\"abc_-1\",\"title\":\"x\",\"shortDescription\":\"One \\\"two\\\"\\n0:00 A\"}<script>var ytInitialData = " + data + ";</script>"
        let page = try XCTUnwrap(WatchPage.read(html, id: "abc_-1"))
        XCTAssertEqual(page.description, "One \"two\"\n0:00 A")
        XCTAssertEqual(page.chapters, "0:00 Paper Moon\n3:07 Low Tide\n61:40 Night Ferry")
        XCTAssertEqual(page.list, page.chapters, "the one that lists more songs")
        XCTAssertEqual(TrackList.parse(description: page.list, duration: 3900)?.map(\.text), ["Paper Moon", "Low Tide", "Night Ferry"])
    }

    func testAPageWithoutTheDetailsStillHasItsText() throws {
        let page = try XCTUnwrap(WatchPage.read("var ytInitialData = " + data + ";</script>", id: "abc"))
        XCTAssertTrue(page.description.hasPrefix("My mix\n0:00 Aster"))
        XCTAssertNil(WatchPage.read("<html>nothing</html>", id: "abc"))
        XCTAssertNil(WatchPage.request(id: "a&b=c"))
        XCTAssertEqual(WatchPage.request(id: "abc_-1")?.url?.absoluteString, "https://www.youtube.com/watch?v=abc_-1")
    }
}
