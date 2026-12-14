// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu
import Foundation

/// What the page reader sent for real YouTube Music pages, saved on 14 December 2026 from a browser
/// that was left muted. The self-test hands each one to the app as the browser would and checks what
/// song the app made of it and whether lyrics, timed ones above all, came back. The two-minute clip is
/// the 65-second one with another length (and a made-up id): a clip long enough to take the studio lyrics.
enum YouTubeMusicFixtures {
    struct Page {
        let name: String
        /// The page's own JSON, with the position in the video left to the test.
        let json: String
        /// The song and artist the app should settle on; nil where the test only reports what it got.
        let expect: (title: String, artist: String)?
        /// Whether the song, its lyrics and where they start and end must all be right for the test to pass.
        let required: Bool
        /// Whether lyrics must at least come back.
        let needsLyrics: Bool
        /// Where the lyrics should line up when the page is a video longer than the song.
        let seconds: Double

        /// The video's id, as the page reported it.
        var id: String {
            guard let data = json.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return "" }
            return object["id"] as? String ?? ""
        }
    }

    static let pages: [Page] = [
        Page(
            name: "Blinding Lights (YouTube Music song)",
            json: #"{"ok":true,"api":true,"music":true,"id":"J7p4bzqLvCw","title":"Blinding Lights","author":"The Weeknd","t":11.0,"dur":202,"r":1,"n":1797256022389,"paused":false,"ad":false,"mt":"Blinding Lights","mb":"The Weeknd • Blinding Lights • 2019","tr":[]}"#,
            expect: ("Blinding Lights", "The Weeknd"), required: true, needsLyrics: true, seconds: 202
        ),
        Page(
            name: "晴天 (YouTube Music song)",
            json: #"{"ok":true,"api":true,"music":true,"id":"SJKoWAd5ySo","title":"晴天","author":"周杰倫","t":2.6,"dur":270,"r":1,"n":1797256040619,"paused":false,"ad":false,"mt":"晴天","mb":"周杰倫 • 葉惠美 • 2003","tr":[]}"#,
            expect: ("晴天", "周杰倫"), required: true, needsLyrics: true, seconds: 270
        ),
        Page(
            name: "夜に駆ける (YouTube Music song)",
            json: #"{"ok":true,"api":true,"music":true,"id":"by4SYYWlhEs","title":"夜に駆ける","author":"YOASOBI","t":2.6,"dur":261,"r":1,"n":1797256058580,"paused":false,"ad":false,"mt":"夜に駆ける","mb":"YOASOBI • 夜に駆ける • 2019","tr":[]}"#,
            expect: ("夜に駆ける", "YOASOBI"), required: true, needsLyrics: true, seconds: 261
        ),
        Page(
            name: "Dynamite (YouTube Music song)",
            json: #"{"ok":true,"api":true,"music":true,"id":"HaEYUJ2aRHs","title":"Dynamite","author":"BTS","t":2.5,"dur":199,"r":1,"n":1797256073266,"paused":false,"ad":false,"mt":"Dynamite","mb":"BTS • BE • 2020","tr":[]}"#,
            expect: ("Dynamite", "BTS"), required: true, needsLyrics: true, seconds: 199
        ),
        Page(
            name: "Physical (YouTube Music song)",
            json: #"{"ok":true,"api":true,"music":true,"id":"Yegn0dZ-BfY","title":"Physical","author":"Dua Lipa","t":2.5,"dur":194,"r":1,"n":1797256082864,"paused":false,"ad":false,"mt":"Physical","mb":"Dua Lipa • Future Nostalgia • 2020","tr":[]}"#,
            expect: ("Physical", "Dua Lipa"), required: true, needsLyrics: true, seconds: 194
        ),
        Page(
            name: "Blinding Lights (official video on YouTube Music)",
            json: #"{"ok":true,"api":true,"music":true,"id":"4NRXx6U8ABQ","title":"Blinding Lights (Official Video)","author":"The Weeknd","t":32.2,"dur":262.521,"r":1,"n":1797255975014,"paused":false,"ad":false,"mt":"Blinding Lights (Official Video)","mb":"The Weeknd • 1B views • 11M likes","cat":"","tr":[{"lc":"en","k":""}]}"#,
            expect: ("Blinding Lights", "The Weeknd"), required: false, needsLyrics: true, seconds: 200
        ),
        Page(
            name: "65-second live clip with a messy title",
            json: #"{"ok":true,"api":true,"music":true,"id":"1Y4PuXdYSQI","title":"The Weeknd   Blinding Lights Live On The 2020 MTV VMAs","author":"Raising Bass","t":1.8,"dur":64.981,"r":1,"n":1797256092697,"paused":false,"ad":false,"mt":"The Weeknd   Blinding Lights Live On The 2020 MTV VMAs","mb":"Raising Bass • 27 views • 1 like","tr":[{"lc":"nl","k":"asr"}]}"#,
            expect: nil, required: false, needsLyrics: false, seconds: 65
        ),
        Page(
            name: "two-minute live clip with the same messy title",
            json: #"{"ok":true,"api":true,"music":true,"id":"1Y4PuXdYSQJ","title":"The Weeknd   Blinding Lights Live On The 2020 MTV VMAs","author":"Raising Bass","t":1.8,"dur":120,"r":1,"n":1797256092697,"paused":false,"ad":false,"mt":"The Weeknd   Blinding Lights Live On The 2020 MTV VMAs","mb":"Raising Bass • 27 views • 1 like","tr":[]}"#,
            expect: nil, required: false, needsLyrics: true, seconds: 120
        ),
    ]

    /// The page's JSON with the playback position set.
    static func json(of page: Page, at position: Double) -> String {
        guard let data = page.json.data(using: .utf8),
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return page.json }
        object["t"] = min(position, max(page.seconds - 1, 0))
        guard let out = try? JSONSerialization.data(withJSONObject: object), let text = String(data: out, encoding: .utf8) else { return page.json }
        return text
    }
}
