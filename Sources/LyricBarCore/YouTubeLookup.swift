// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

extension LyricsProvider {
    /// For a video whose title could not be read as a song and an artist: looks the song up the
    /// other way round. It searches the lyric database for each plausible reading of the title
    /// and for each word group in it, and takes a timed record only when the record's own track
    /// name appears in the video's title and its length agrees (`YouTubeTitle.score`). So it does
    /// not matter where in the title the song's name stands, or how much is written around it.
    ///
    /// `tried` are the readings an ordinary lookup has already been through. The search stops at
    /// the first record that fits, and after two failed requests.
    public func lookupVideo(
        _ video: YouTubeTitle.VideoText,
        duration: TimeInterval,
        tried: [TrackQuery] = [],
        seen: [LRCLIBRecord] = []
    ) async throws -> LookupResult {
        var run = VideoSearch(video: video, duration: duration)
        // What an ordinary lookup turned up and turned down for its length can still be the studio recording.
        run.seen = seen.withoutOverruns
        let done = Set(tried.map { Self.pairKey($0.title, $0.artist) })

        var steps: [VideoSearch.Step] = []
        var queued = Set<String>()
        func queue(title: String?, artist: String?, text: String?) {
            let step = VideoSearch.Step(title: title, artist: artist, text: text)
            guard queued.insert(step.id).inserted, steps.count < 18 else { return }
            steps.append(step)
        }
        func queueWithScripts(title: String?, artist: String?, text: String?) {
            queue(title: title, artist: artist, text: text)
            let all = [title, artist, text].compactMap { $0 }
            guard all.contains(where: ChineseScript.containsHan) else { return }
            for direction in [ChineseScript.Direction.toSimplified, .toTraditional] {
                let converted = (
                    title.map { ChineseScript.convert($0, direction) },
                    artist.map { ChineseScript.convert($0, direction) },
                    text.map { ChineseScript.convert($0, direction) }
                )
                if converted.0 != title || converted.1 != artist || converted.2 != text {
                    queue(title: converted.0, artist: converted.1, text: converted.2)
                }
            }
        }

        // The likeliest readings first, then each word group of the title (that is the part that
        // does not depend on guessing the split), then a few more readings.
        let guesses = YouTubeTitle.candidates(video).filter { !done.contains(Self.pairKey($0.title, $0.artist)) }
        for guess in guesses.prefix(2) {
            queueWithScripts(title: guess.title, artist: guess.artist.isEmpty ? nil : guess.artist, text: nil)
        }
        for text in YouTubeTitle.searchTexts(video) {
            queueWithScripts(title: nil, artist: nil, text: text)
        }
        for guess in guesses.dropFirst(2).prefix(2) {
            queue(title: guess.title, artist: guess.artist.isEmpty ? nil : guess.artist, text: nil)
        }

        // Three searches at a time: the database takes a second or more for each, and a title can need a dozen. What
        // they find is looked at in the order above, so asking sooner does not change which one is taken.
        var next = 0
        while next < steps.count, run.failures < 2 {
            let batch = Array(steps[next..<min(next + (next == 0 || run.failures > 0 ? 1 : 3), steps.count)])
            next += batch.count
            let source = client
            let answers = await withTaskGroup(of: (Int, Result<[LRCLIBRecord], Error>).self) { group in
                for (index, step) in batch.enumerated() {
                    group.addTask {
                        do { return (index, .success(try await source.search(title: step.title, artist: step.artist, query: step.text))) }
                        catch { return (index, .failure(error)) }
                    }
                }
                var all: [Int: Result<[LRCLIBRecord], Error>] = [:]
                for await (index, answer) in group { all[index] = answer }
                return all
            }
            try Task.checkCancellation()
            for (index, step) in batch.enumerated() {
                guard let answer = answers[index] else { continue }
                if let record = try run.take(answer, for: step) {
                    run.trace.append("  found by the song's name in the video's title: \(VideoSearch.describe(record))")
                    return LookupResult(record: record, failure: nil, trace: run.trace, candidates: run.seen)
                }
            }
        }
        if run.trace.isEmpty { run.trace.append("  no other reading of the video's title to try") }
        // A sped-up or slowed video is the studio recording at another speed: its lines are multiplied, not moved.
        if duration > 0, let claim = SpeedVariant.claim(in: video.title),
           let sped = SpeedVariant.resolve(claim: claim, among: run.seen, videoLength: duration, isSong: { YouTubeTitle.isSong($0, in: video) }) {
            run.trace.append(sped.note)
            return LookupResult(record: sped.record, failure: nil, trace: run.trace, candidates: run.seen,
                                studioOnly: true, speed: SpeedChange(factor: sped.factor, studioLength: sped.studioLength))
        }
        // No copy is timed to a recording this long. A music video or a live clip is seldom as long as the
        // studio recording, so the song is taken by its name and artist, and the copy most others agree on
        // is used with the studio recording's timing. The caller moves it and says it is a guess.
        if let studio = StudioTiming.pick(among: run.seen, for: video, duration: duration) {
            run.trace.append("  no copy is as long as this video (\(Int(duration.rounded())) s); using the studio recording's timing: \(VideoSearch.describe(studio))")
            return LookupResult(record: studio, failure: nil, trace: run.trace, candidates: run.seen, studioOnly: true)
        }
        // A television clip or a cover that names the song in 《》 and somebody else than its singer.
        if let shared = SharedWords.pick(among: run.seen, for: video, duration: duration) {
            run.trace.append("  the title sets the song's name apart and most copies of that name have the same words: \(VideoSearch.describe(shared))")
            return LookupResult(record: shared, failure: nil, trace: run.trace, candidates: run.seen, studioOnly: true)
        }
        // Words without times are still the song's words; hearing the song can give them their times.
        if let text = run.seen.filter({ !$0.hasSynced && YouTubeTitle.isText($0, of: video, duration: duration) })
            .min(by: { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }) {
            run.trace.append("  only lyrics without times: \(VideoSearch.describe(text))")
            return LookupResult(record: text, failure: nil, trace: run.trace, candidates: run.seen)
        }
        return LookupResult(record: nil, failure: run.firstFailure, trace: run.trace, candidates: run.seen)
    }

    /// A video whose lyrics were not found under `query`: looked for by what its title says, then by the names the
    /// song has on Apple Music (키키 is KiiiKiii abroad), and what is found gets its word timing moved onto the video.
    public func lookupVideo(
        _ video: YouTubeTitle.VideoText,
        query: TrackQuery,
        words: [any FallbackLyricsSource],
        names: (any SongNameSource)?,
        seen: [LRCLIBRecord] = []
    ) async throws -> LookupResult {
        var asked = query
        var result = try await lookupVideo(video, duration: query.duration, tried: [query, query.cleaned()], seen: seen)
        if result.record?.hasSynced != true, result.failure == nil, let names {
            for name in await names.names(for: query, isVideo: true) {
                result.trace.append("also known as \"\(name.title)\" by \"\(name.artist)\":")
                let text = YouTubeTitle.VideoText(title: "\(name.artist) - \(name.title)", channel: name.artist)
                let again = try await lookupVideo(text, duration: query.duration)
                result.trace += again.trace
                guard let other = again.record, other.hasSynced || result.record == nil else { continue }
                let trace = result.trace
                result = again
                result.trace = trace
                asked = name
                if other.hasSynced { break }
            }
        }
        guard let found = result.record, found.hasSynced, !WordTimingUpgrade.hasWords(found), !words.isEmpty else { return result }
        let moved = await shiftedWordCopy(for: found, query: asked, seen: result.candidates, sources: words, alsoAsPlaying: true)
        result.trace += moved.trace
        if let better = moved.record {
            result.timingBase = found
            result.record = better
        }
        return result
    }

    /// The song in a music video from a source that goes by the song's own length, with the studio recording's timing. The
    /// caller moves it by how much longer the video is, and says it is a guess.
    public func studioCopy(for query: TrackQuery, from source: any FallbackLyricsSource, lengths: AppleSongNames) async -> LookupResult? {
        guard let length = await lengths.studioLength(for: query) else { return nil }
        var song = query
        song.duration = length
        guard let found = await source.find(song), found.hasSynced else { return nil }
        let record = LRCLIBRecord(id: found.id, trackName: found.trackName, artistName: found.artistName, albumName: found.albumName,
                                  duration: length, plainLyrics: found.plainLyrics, syncedLyrics: found.syncedLyrics)
        return LookupResult(
            record: record, failure: nil,
            trace: ["the song itself is \(Int(length.rounded())) s long: found under that length from \(LyricSourceName.name(forRecordID: found.id))"], studioOnly: true)
    }

    private static func pairKey(_ title: String, _ artist: String) -> String {
        YouTubeTitle.key(title) + "|" + YouTubeTitle.key(artist)
    }
}

private struct VideoSearch {
    struct Step: Sendable {
        var title: String?
        var artist: String?
        var text: String?

        var id: String { "\(title ?? "")|\(artist ?? "")|\(text ?? "")" }

        var label: String {
            if let text { return "text \"\(text)\"" }
            guard let title else { return "nothing" }
            guard let artist else { return "\"\(title)\"" }
            return "\"\(title)\" by \"\(artist)\""
        }
    }

    let video: YouTubeTitle.VideoText
    let duration: TimeInterval
    var trace: [String] = []
    var failures = 0
    var firstFailure: String?
    var seen: [LRCLIBRecord] = []

    init(video: YouTubeTitle.VideoText, duration: TimeInterval) {
        self.video = video
        self.duration = duration
    }

    /// The best record among a step's results that fits the video, if any.
    mutating func take(_ answer: Result<[LRCLIBRecord], Error>, for step: Step) throws -> LRCLIBRecord? {
        do {
            let found = try answer.get()
            let records = found.withoutOverruns
            seen.append(contentsOf: records)
            var best: (record: LRCLIBRecord, score: Double)?
            for record in records {
                guard let score = YouTubeTitle.score(record, for: video, duration: duration) else { continue }
                if best == nil || score < best!.score { best = (record, score) }
            }
            trace.append("  search \(step.label): \(found.count) result\(found.count == 1 ? "" : "s")\(records.count == found.count ? "" : " (\(found.count - records.count) ignored: their lines run past the length they list)")\(best == nil ? "" : ", one fits")")
            return best?.record
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            failures += 1
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if firstFailure == nil { firstFailure = message }
            trace.append("  search \(step.label): failed (\(message))")
            return nil
        }
    }

    static func describe(_ r: LRCLIBRecord) -> String {
        let length = r.duration.map { "\(Int($0.rounded())) s" } ?? "unknown length"
        return "#\(r.id) \"\(r.trackName ?? "?")\" by \"\(r.artistName ?? "?")\", \(r.hasSynced ? "timed" : "text only"), \(length)"
    }
}
