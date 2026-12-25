// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// A wide spread of the titles people really play from YouTube, and the song each one is.
/// The first test needs no network: it checks that the song and artist are among the readings
/// the app tries. The second asks the real lyric database and writes a table of what came back.
final class TitleCorpusTests: XCTestCase {
    /// The same words, in either Chinese script, one inside the other counts.
    static func same(_ a: String, _ b: String) -> Bool {
        let x = YouTubeTitle.key(a), y = YouTubeTitle.key(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return x == y || x.contains(y) || y.contains(x)
    }

    static func isSong(title: String, artist: String, _ c: TitleCase) -> Bool {
        c.titles.contains { same(title, $0) } && (artist.isEmpty || c.artists.contains { same(artist, $0) })
    }

    private func guesses(_ c: TitleCase) -> [YouTubeTitle.Guess] {
        switch c.source {
        case .video:
            return YouTubeTitle.candidates(.init(title: c.raw, channel: c.channel))
        case .musicBar:
            return YouTubeTitle.fromMusicBar(title: c.raw, byline: c.byline).map { [$0] } ?? []
        }
    }

    func testEveryTitleHasTheSongAmongItsReadings() {
        var missing: [String] = []
        var first = 0
        for c in TitleCorpus.cases where c.required {
            let list = guesses(c)
            var found = list.firstIndex { Self.isSong(title: $0.title, artist: $0.artist, c) }
            // The channel stands in for the artist when the title names none.
            if found == nil {
                let channel = YouTubeTitle.cleanChannel(c.channel)
                found = list.firstIndex { guess in c.titles.contains { Self.same(guess.title, $0) } && Self.isSong(title: guess.title, artist: channel, c) }
            }
            if found == 0 { first += 1 }
            if found == nil {
                let shown = list.prefix(4).map { "\"\($0.title)\" / \"\($0.artist)\"" }.joined(separator: "; ")
                missing.append("\"\(c.raw)\" (\(c.channel)): wanted \(c.titles[0]) by \(c.artists[0]); got \(shown)")
            }
        }
        let total = TitleCorpus.cases.filter(\.required).count
        print("TITLE CORPUS (offline): \(total - missing.count) of \(total) have the song among the readings, \(first) as the first reading")
        XCTAssertTrue(missing.isEmpty, "\(missing.count) title(s) never read as the song:\n" + missing.joined(separator: "\n"))
    }

    func testNamesWrittenAsHashtagsAreRead() {
        let one = YouTubeTitle.parse(title: "【纯享】#某歌手 《#纸飞机》现场 OST《#某部剧》 | 某节目 | SomeTV", channel: "SomeTV")
        XCTAssertEqual(one.title, "纸飞机")
        XCTAssertEqual(one.artist, "某歌手")
        XCTAssertEqual(YouTubeTitle.parse(title: "Some Band - Paper Planes #live #music", channel: "x").title, "Paper Planes")
        XCTAssertEqual(YouTubeTitle.parse(title: "Some Band - #PaperPlanes", channel: "x").title, "PaperPlanes")
        XCTAssertEqual(YouTubeTitle.withoutHashtags("Prelude in C# minor #1"), "Prelude in C# minor #1")
        XCTAssertEqual(YouTubeTitle.plainName("纸飞机 (电视剧《某部剧》主题曲)"), "纸飞机")
        XCTAssertEqual(YouTubeTitle.plainName("Paper Planes (Remix)"), "Paper Planes (Remix)")
    }

    func testPerformanceTitlesAreRecognised() {
        for title in [
            "Adele - Hello (Live at the Royal Albert Hall)", "Coldplay - Yellow (Live in São Paulo)", "Queen - Bohemian Rhapsody (Live Aid 1985)",
            "【現場】周杰倫 晴天 演唱會", "薛之谦《演员》纯享版", "Hallelujah (Piano Cover)", "翻唱 光年之外", "Ed Sheeran - Perfect (Acoustic Session)",
        ] {
            XCTAssertTrue(YouTubeTitle.isPerformance(title), title)
        }
        for title in [
            "The Weeknd - Blinding Lights (Official Video)", "周杰倫 Jay Chou【七里香 Qi-Li-Xiang】-Official Music Video",
            "Taylor Swift - Anti-Hero (Official Music Video)", "Alive - Pearl Jam", "Olivia Rodrigo - drivers license",
        ] {
            XCTAssertFalse(YouTubeTitle.isPerformance(title), title)
        }
    }
}

/// Asks the real lyric database about every title in the corpus, the way the app does for a
/// video: the first reading of the title, then the other readings and the words inside it.
/// Only runs when `LYRICBAR_LIVE_TITLES=1`, so an ordinary `swift test` stays offline.
final class TitleCorpusLiveTests: XCTestCase {
    private enum Verdict { case right, wrong, none, error }

    private struct Row {
        var c: TitleCase
        var verdict: Verdict
        var found: String
        var trace: String
    }

    private func look(_ c: TitleCase, with provider: LyricsProvider) async -> Row {
        var guess: YouTubeTitle.Guess
        switch c.source {
        case .video: guess = YouTubeTitle.parse(title: c.raw, channel: c.channel)
        case .musicBar: guess = YouTubeTitle.fromMusicBar(title: c.raw, byline: c.byline) ?? .init(title: c.raw, artist: "")
        }
        if guess.artist.isEmpty { guess.artist = YouTubeTitle.cleanChannel(c.channel) }
        let query = TrackQuery(title: guess.title, artist: YouTubeTitle.cleanChannel(guess.artist), album: "", duration: c.seconds)
        let reading = "read as \"\(guess.title)\" by \"\(guess.artist)\""
        do {
            var result = try await provider.lookup(query)
            var trace = result.trace
            if result.record?.hasSynced != true, result.failure == nil, c.source == .video {
                let again = try await provider.lookupVideo(.init(title: c.raw, channel: c.channel), duration: c.seconds, tried: [query, query.cleaned()])
                trace += again.trace
                if let record = again.record { result.record = record } else if result.record == nil { result.failure = again.failure }
            }
            if let record = result.record, record.hasSynced {
                let name = record.trackName ?? "", artist = record.artistName ?? ""
                // Some records in the database have the title and the artist the wrong way round: the same song.
                let straight = c.titles.contains { TitleCorpusTests.same(name, $0) } && c.artists.contains { TitleCorpusTests.same(artist, $0) }
                let swapped = c.titles.contains { TitleCorpusTests.same(artist, $0) } && c.artists.contains { TitleCorpusTests.same(name, $0) }
                let titleOnly = c.titles.contains { TitleCorpusTests.same(name, $0) } && TitleCorpusTests.same(artist, name)
                // Some records carry both in the track name ("Singer - Song") with a made-up artist.
                let combined = c.titles.contains { TitleCorpusTests.same(name, $0) } && c.artists.contains { TitleCorpusTests.same(name, $0) }
                let right = straight || swapped || titleOnly || combined
                return Row(c: c, verdict: right ? .right : .wrong, found: "\"\(name)\" by \"\(artist)\" (\(Int(record.duration ?? 0)) s)", trace: reading + "; " + trace.suffix(4).joined(separator: " / "))
            }
            if let failure = result.failure {
                return Row(c: c, verdict: .error, found: failure, trace: reading)
            }
            let lengths = result.candidates.compactMap(\.duration).map { String(Int($0)) }.prefix(8).joined(separator: ",")
            return Row(c: c, verdict: .none, found: "nothing timed (lengths seen: \(lengths))", trace: reading + "; " + trace.suffix(4).joined(separator: " / "))
        } catch {
            return Row(c: c, verdict: .error, found: "\(error)", trace: reading)
        }
    }

    func testRealLookups() async throws {
        guard ProcessInfo.processInfo.environment["LYRICBAR_LIVE_TITLES"] == "1" else {
            throw XCTSkip("set LYRICBAR_LIVE_TITLES=1 to ask the real lyric database")
        }
        let provider = LyricsProvider()
        let cases = TitleCorpus.cases
        var rows = [Row?](repeating: nil, count: cases.count)
        var next = 0
        while next < cases.count {
            let batch = Array(next..<min(next + 2, cases.count))
            next += batch.count
            await withTaskGroup(of: (Int, Row).self) { group in
                for index in batch {
                    group.addTask {
                        var row = await self.look(cases[index], with: provider)
                        if row.verdict == .error {
                            // The server was busy: wait and ask again once.
                            try? await Task.sleep(nanoseconds: 6_000_000_000)
                            row = await self.look(cases[index], with: provider)
                        }
                        return (index, row)
                    }
                }
                for await (index, row) in group { rows[index] = row }
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        let done = rows.compactMap { $0 }
        let required = done.filter { $0.c.required }
        let right = required.filter { $0.verdict == .right }.count
        let wrong = required.filter { $0.verdict == .wrong }
        let none = required.filter { $0.verdict == .none }
        let errors = required.filter { $0.verdict == .error }

        var table = "# Title corpus: real lookups\n\n"
        table += "**\(right) of \(required.count) right**, \(wrong.count) wrong song, \(none.count) nothing found, \(errors.count) request errors. "
        table += "Not counted (live, slowed, sped up): \(done.count - required.count).\n\n"
        table += "| Result | Video title | Channel | Wanted | Got | How |\n|---|---|---|---|---|---|\n"
        func cell(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ") }
        for row in done.sorted(by: { ($0.verdict == .right ? 1 : 0) < ($1.verdict == .right ? 1 : 0) }) {
            let label: String
            switch row.verdict {
            case .right: label = row.c.required ? "ok" : "ok (not counted)"
            case .wrong: label = row.c.required ? "WRONG SONG" : "wrong (not counted)"
            case .none: label = row.c.required ? "NOTHING" : "nothing (not counted)"
            case .error: label = "ERROR"
            }
            table += "| \(label) | \(cell(row.c.raw)) | \(cell(row.c.channel)) | \(cell(row.c.titles[0])) by \(cell(row.c.artists[0])) | \(cell(row.found)) | \(cell(row.trace + (row.c.note.isEmpty ? "" : " [" + row.c.note + "]"))) |\n"
        }
        print(table)
        if let path = ProcessInfo.processInfo.environment["GITHUB_STEP_SUMMARY"], let data = (table + "\n").data(using: .utf8),
           let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        }
        XCTAssertTrue(wrong.isEmpty && none.isEmpty, "\(wrong.count) wrong and \(none.count) not found of \(required.count): see the table above")
    }
}
