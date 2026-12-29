// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

/// Looks up a sample of songs that were on Apple Music's charts (`scripts/coverage/charts.tsv`: country, title, artist,
/// album, seconds) the way the app does, and counts how many get lyrics, and how many the time of every word.
/// Only runs when `LYRICBAR_COVERAGE=1` (the Coverage workflow), so an ordinary `swift test` stays offline.
/// Prints times and counts, never the lyrics.
final class CoverageAudit: XCTestCase {
    private struct Row {
        var name: String
        var country: String
        var kind = "none"
        var share = 0.0
        var source = ""
        var trace: [String] = []
        var seconds = 0.0
    }

    /// Every word of a copy and when it begins, as letters that can be laid beside another copy's.
    private func letters(of record: LRCLIBRecord) -> (letters: [UInt32], starts: [Double?]) {
        var letters: [UInt32] = [], starts: [Double?] = []
        for line in WordPace.filled(LRC.parse(record.syncedLyrics ?? "")) {
            let words = line.words.count > 1 ? line.words : line.pace.count > 1 ? line.pace : [LyricWord(time: line.time, text: line.text)]
            for word in words {
                for (i, scalar) in ChineseScript.matchKey(word.text).unicodeScalars.enumerated() {
                    letters.append(scalar.value)
                    starts.append(i == 0 ? word.time : nil)
                }
            }
        }
        return (letters, starts)
    }

    /// Songs somebody timed word by word by hand, looked up as if that copy did not exist: how far off each word is.
    func testWordsAgainstHandTimedCopies() async throws {
        guard ProcessInfo.processInfo.environment["LYRICBAR_COVERAGE"] == "1" else {
            throw XCTSkip("set LYRICBAR_COVERAGE=1 to measure the words")
        }
        let amll = AMLLSource(store: AMLLIndexStore())
        var off: [String: [Double]] = [:]
        var songs: [String: Int] = [:]
        for fields in try Self.songs() {
            let query = TrackQuery(title: fields[1], artist: fields[2], album: fields[3], duration: Double(fields[4]) ?? 0)
            guard let truth = await amll.find(query), WordTimingUpgrade.hasWords(truth) else { continue }
            let found = try? await LyricsProvider().lookup(
                query, extra: FallbackChain([KugouSource(), NetEaseSource()]), words: KugouSource(), moreWords: [BetterLyricsSource()], names: AppleSongNames()
            )
            guard let record = found?.record, record.hasSynced else { songs["none", default: 0] += 1; continue }
            let kind = WordTimingUpgrade.hasWords(record) ? "words" : "lines"
            let a = letters(of: truth), b = letters(of: record)
            guard let partner = WordWeave.align(a.letters, b.letters) else { continue }
            let gaps = partner.enumerated().compactMap { i, j -> Double? in
                guard j >= 0, let real = a.starts[i], let guess = b.starts[j] else { return nil }
                return guess - real
            }
            guard gaps.count >= 20 else { songs["other words", default: 0] += 1; continue }
            songs[kind, default: 0] += 1
            let far = gaps.map(abs).sorted()
            off[kind, default: []] += far
            print("COV WORDS [\(kind)] \(fields[1]) / \(fields[2]): middle \(String(format: "%.2f", far[far.count / 2])) s, nine in ten \(String(format: "%.2f", far[far.count * 9 / 10])) s, \(LyricSourceName.name(forRecordID: record.id))")
        }
        for (kind, all) in off {
            let far = all.sorted()
            let near = Double(far.filter { $0 <= 0.3 }.count) / Double(far.count)
            print("COV TOTAL WORDS [\(kind)]: \(far.count) words, middle \(String(format: "%.2f", far[far.count / 2])) s, nine in ten \(String(format: "%.2f", far[far.count * 9 / 10])) s, within 0.3 s \(Int(near * 100))%")
        }
        print("COV TOTAL WORDS songs: \(songs)")
    }

    private static func songs() throws -> [[String]] {
        let other = ProcessInfo.processInfo.environment["LYRICBAR_SONGS"] ?? ""
        let file = !other.isEmpty ? URL(fileURLWithPath: other) : URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/coverage/charts.tsv")
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map { $0.components(separatedBy: "\t") }.filter { $0.count == 5 }
    }

    private func look(_ fields: [String], _ sources: [any FallbackLyricsSource], amll: any FallbackLyricsSource, video: Bool) async -> Row {
        var row = Row(name: "\(fields[1]) / \(fields[2]) (\(fields[4]) s)", country: fields[0])
        let started = Date()
        // A video is usually some seconds longer than the song.
        let duration = (Double(fields[4]) ?? 0) + (video ? 14 : 0)
        let query = TrackQuery(title: fields[1], artist: fields[2], album: video ? "" : fields[3], duration: duration)
        let words = sources.filter(\.givesWordTiming)
        do {
            var result = try await LyricsProvider().lookup(
                query, first: amll, extra: FallbackChain(sources), words: words.first, moreWords: Array(words.dropFirst()),
                names: AppleSongNames(), isVideo: video, anyLength: true
            )
            if video, result.record?.hasSynced != true, result.failure == nil {
                // The app then reads the video's own title, and takes the studio recording's lyrics to move them onto it.
                let text = YouTubeTitle.VideoText(title: "\(fields[2]) - \(fields[1]) (Official Music Video)", channel: fields[2])
                let again = try await LyricsProvider().lookupVideo(text, query: query, words: words, names: AppleSongNames(), seen: result.candidates)
                result.trace += again.trace
                result.record = again.record ?? result.record
                result.failure = again.failure
                if result.record?.hasSynced != true, let studio = await LyricsProvider().studioCopy(for: query, from: FallbackChain([amll] + sources), lengths: AppleSongNames()) {
                    result.trace += studio.trace
                    result.record = studio.record
                    result.failure = nil
                }
            }
            row.trace = result.trace + (result.failure.map { ["failed: \($0)"] } ?? [])
            if let record = result.record {
                row.source = LyricSourceName.name(forRecordID: record.id)
                let lines = LRC.parse(record.syncedLyrics ?? "").filter { !$0.text.isEmpty }
                row.share = lines.isEmpty ? 0 : Double(lines.filter { !$0.words.isEmpty }.count) / Double(lines.count)
                row.kind = !record.hasSynced ? (record.hasPlainText ? "text" : "instrumental") : (row.share >= 0.5 ? "words" : "lines")
            } else if result.failure != nil {
                row.kind = "failed"
            }
        } catch {
            row.kind = "failed"
            row.trace = [error.localizedDescription]
        }
        row.seconds = Date().timeIntervalSince(started)
        return row
    }

    func testChartSongs() async throws {
        guard ProcessInfo.processInfo.environment["LYRICBAR_COVERAGE"] == "1" else {
            throw XCTSkip("set LYRICBAR_COVERAGE=1 to look the chart songs up")
        }
        let songs = try Self.songs()
        let amll = AMLLSource(store: AMLLIndexStore())
        let sources: [any FallbackLyricsSource] = [amll, KugouSource(), BetterLyricsSource(), NetEaseSource()]
        _ = await amll.find(TrackQuery(title: "晴天", artist: "周杰伦", album: "", duration: 269))
        for video in [false, true] {
            // Every third song again as a video.
            let wanted = video ? songs.enumerated().filter { $0.offset % 3 == 0 }.map(\.element) : songs
            var rows: [Row] = []
            var next = 0
            while next < wanted.count {
                let batch = Array(wanted[next..<min(next + 3, wanted.count)])
                next += batch.count
                await withTaskGroup(of: Row.self) { group in
                    for fields in batch {
                        group.addTask {
                            let row = await self.look(fields, sources, amll: amll, video: video)
                            guard row.kind == "failed" else { return row }
                            // The app looks again a few seconds after a failed request too.
                            try? await Task.sleep(nanoseconds: 6_000_000_000)
                            return await self.look(fields, sources, amll: amll, video: video)
                        }
                    }
                    for await row in group { rows.append(row) }
                }
                // The app asks about one song at a time; LRCLIB turns away anyone asking about many at once.
                try await Task.sleep(nanoseconds: 2_500_000_000)
            }
            let label = video ? "AS VIDEO" : "AS SONG"
            for row in rows.sorted(by: { $0.kind < $1.kind }) {
                print("COV \(label) [\(row.kind)] \(row.country) \(row.name): \(row.source) \(Int(row.share * 100))% of lines, \(String(format: "%.1f", row.seconds)) s")
                if row.kind != "words" { for step in row.trace.suffix(16) { print("COV     \(step)") } }
            }
            var counts: [String: Int] = [:]
            for row in rows { counts[row.kind, default: 0] += 1 }
            let sources = Dictionary(grouping: rows, by: \.source).mapValues(\.count)
            let times = rows.map(\.seconds).sorted()
            print("COV TOTAL \(label): \(rows.count) songs, \(counts.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")); "
                + "full words \(rows.filter { $0.share >= 0.95 }.count); sources \(sources); time middle \(String(format: "%.1f", times[times.count / 2])) s, slowest tenth \(String(format: "%.1f", times[times.count * 9 / 10])) s")
        }
    }
}
