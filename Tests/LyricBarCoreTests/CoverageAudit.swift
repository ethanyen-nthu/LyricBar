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

    private func look(_ fields: [String], _ sources: [any FallbackLyricsSource], amll: any FallbackLyricsSource, video: Bool) async -> Row {
        var row = Row(name: "\(fields[1]) / \(fields[2]) (\(fields[4]) s)", country: fields[0])
        let started = Date()
        // A video is usually some seconds longer than the song.
        let duration = (Double(fields[4]) ?? 0) + (video ? 14 : 0)
        let query = TrackQuery(title: fields[1], artist: fields[2], album: video ? "" : fields[3], duration: duration)
        let words = sources.filter(\.givesWordTiming)
        do {
            let result = try await LyricsProvider().lookup(
                query, first: amll, extra: FallbackChain(sources), words: words.first, moreWords: Array(words.dropFirst()), isVideo: video
            )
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
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/coverage/charts.tsv")
        let songs = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map { $0.components(separatedBy: "\t") }.filter { $0.count == 5 }
        let amll = AMLLSource(store: AMLLIndexStore())
        let sources: [any FallbackLyricsSource] = [amll, KugouSource(), BetterLyricsSource(), NetEaseSource()]
        _ = await amll.find(TrackQuery(title: "晴天", artist: "周杰伦", album: "", duration: 269))
        for video in [false, true] {
            // Every third song again as a video.
            let wanted = video ? songs.enumerated().filter { $0.offset % 3 == 0 }.map(\.element) : songs
            var rows: [Row] = []
            var next = 0
            while next < wanted.count {
                let batch = Array(wanted[next..<min(next + 4, wanted.count)])
                next += batch.count
                await withTaskGroup(of: Row.self) { group in
                    for fields in batch { group.addTask { await self.look(fields, sources, amll: amll, video: video) } }
                    for await row in group { rows.append(row) }
                }
            }
            let label = video ? "AS VIDEO" : "AS SONG"
            for row in rows.sorted(by: { $0.kind < $1.kind }) {
                print("COV \(label) [\(row.kind)] \(row.country) \(row.name): \(row.source) \(Int(row.share * 100))% of lines, \(String(format: "%.1f", row.seconds)) s")
                if row.kind != "words" { for step in row.trace.suffix(12) { print("COV     \(step)") } }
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
