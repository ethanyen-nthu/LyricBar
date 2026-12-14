// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// A long video whose description names its songs in order but gives no times:
///
///     🎵 Tracklist
///     Blinding Lights
///     Starboy
///     Die For You
///
/// Nothing says where each song starts, and nothing here listens to the audio. A playlist
/// video is usually the songs one after another, so their lengths in the lyric database,
/// added up in order, say about where each one starts. That is a guess, and it is only made
/// when the lengths add up to the length of the video, which is what a plain concatenation
/// does. The guess can be a few seconds out for a song or two (the person has the timing
/// steps for that).
public enum UntimedSongList {
    // MARK: Reading the description

    private static let headerWords = [
        "tracklist", "tracklisting", "tracks", "songs", "songlist", "playlist", "setlist", "musiclist",
        "inthismix", "inthisvideo", "lineup",
        "曲目", "歌單", "歌单", "歌曲", "收錄", "收录", "収録", "トラックリスト", "セットリスト", "트랙리스트", "수록곡",
    ]

    /// The names of the songs listed under a "Tracklist"-like heading (or as a numbered list), in order.
    public static func names(in description: String) -> [String]? {
        let lines = description.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }

        // Under a heading.
        for (index, line) in lines.enumerated() where isHeader(line) {
            var found: [String] = []
            var next = index + 1
            // One blank line between the heading and the list is allowed.
            if next < lines.count, lines[next].isEmpty { next += 1 }
            while next < lines.count {
                let item = lines[next]
                guard !item.isEmpty, let name = songName(from: item) else { break }
                found.append(name)
                next += 1
            }
            if (3...100).contains(found.count) { return found }
        }

        // A numbered list with no heading: "1. Song", "2. Song", "3. Song".
        var run: [String] = []
        var expected = 1
        for line in lines where !line.isEmpty {
            if let (value, rest) = numbered(line), let name = songName(from: rest) {
                if value == expected { run.append(name); expected += 1; continue }
                if value == 1 {
                    if (3...100).contains(run.count) { return run }
                    run = [name]
                    expected = 2
                    continue
                }
            }
            if (3...100).contains(run.count) { return run }
            run = []
            expected = 1
        }
        if (3...100).contains(run.count) { return run }

        // Lines of "Artist - Song" with no heading, four or more in a row.
        var pairs: [String] = []
        for line in lines where !line.isEmpty {
            if (line.contains(" - ") || line.contains(" – ") || line.contains(" — ")), !hasTime(line), let name = songName(from: line) {
                pairs.append(name)
            } else {
                if (4...100).contains(pairs.count) { return pairs }
                pairs = []
            }
        }
        return (4...100).contains(pairs.count) ? pairs : nil
    }

    private static let timeInLine = try! NSRegularExpression(pattern: #"(?<![\d:])\d{1,2}:[0-5]\d(?![\d:])"#)

    private static func hasTime(_ line: String) -> Bool {
        timeInLine.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    private static func isHeader(_ line: String) -> Bool {
        guard !line.isEmpty, line.count <= 40, !line.hasPrefix("#"), !line.contains("http") else { return false }
        let letters = line.lowercased().unicodeScalars.filter { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }
        let squeezed = String(String.UnicodeScalarView(letters))
        guard !squeezed.contains(where: { $0.isNumber }) else { return false }
        return headerWords.contains { squeezed.contains($0) }
    }

    private static let numbering = try! NSRegularExpression(pattern: #"^#?(\d{1,3})\s*[\.\)、]\s*(.*)$"#)

    private static func numbered(_ line: String) -> (Int, String)? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = numbering.firstMatch(in: line, range: range),
              let numberRange = Range(match.range(at: 1), in: line), let restRange = Range(match.range(at: 2), in: line),
              let value = Int(line[numberRange]) else { return nil }
        return (value, String(line[restRange]))
    }

    /// One line of a list as a song name, or nil when it is not one (a sentence, a link, a hashtag).
    private static func songName(from line: String) -> String? {
        var text = line
        // Bullets and symbols in front.
        while let first = text.first, !(first.isLetter || first.isNumber) { text.removeFirst() }
        if let (_, rest) = numbered(text) { text = rest }
        text = text.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2, text.count <= 80, !text.hasPrefix("#"), !text.contains("http"), !text.contains("@"),
              text.contains(where: { $0.isLetter }) else { return nil }
        // A sentence, not a title.
        let words = text.split(separator: " ")
        if words.count > 12 || text.hasSuffix(".") && words.count > 6 { return nil }
        return text
    }

    // MARK: Lengths

    /// A song as the list names it, and the artist when the line gives one ("Artist - Song").
    struct Item {
        var title: String
        var artist: String?
    }

    static func items(from names: [String]) -> [Item] {
        names.map { name in
            let guess = YouTubeTitle.parse(title: name, channel: "")
            if guess.splitFromTitle, !guess.artist.isEmpty { return Item(title: guess.title, artist: guess.artist) }
            return Item(title: guess.title.isEmpty ? name : guess.title, artist: nil)
        }
    }

    struct Match {
        var artist: String
        var duration: Double
    }

    /// The timed copies in the database that are this song.
    static func matches(for item: Item, source: any LyricsSource) async -> [Match] {
        guard let found = try? await source.search(title: item.title, artist: item.artist, query: nil) else { return [] }
        let wanted = YouTubeTitle.key(item.title)
        guard !wanted.isEmpty else { return [] }
        return found.compactMap { record in
            guard record.hasSynced, let length = record.duration, length > 30,
                  let name = record.trackName, let artist = record.artistName else { return nil }
            let key = YouTubeTitle.key(name)
            guard !key.isEmpty, key == wanted || key.hasPrefix(wanted) || wanted.hasPrefix(key) else { return nil }
            return Match(artist: artist, duration: length)
        }
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    /// The singer most of the songs share, when the list names no singers: the artist found for
    /// the most songs, with a nod to one the video's own title names.
    static func commonArtist(_ all: [[Match]], videoTitle: String) -> String? {
        struct Vote { var name: String; var songs: Int }
        var votes: [String: Vote] = [:]
        for list in all {
            var seen = Set<String>()
            for match in list {
                let key = YouTubeTitle.key(match.artist)
                guard !key.isEmpty, seen.insert(key).inserted else { continue }
                votes[key, default: Vote(name: match.artist, songs: 0)].songs += 1
            }
        }
        let titleKey = YouTubeTitle.key(videoTitle)
        let ranked = votes.sorted { a, b in
            let scoreA = Double(a.value.songs) + (titleKey.contains(a.key) ? 0.5 : 0)
            let scoreB = Double(b.value.songs) + (titleKey.contains(b.key) ? 0.5 : 0)
            return scoreA != scoreB ? scoreA > scoreB : a.key < b.key
        }
        guard let best = ranked.first, best.value.songs >= 3, Double(best.value.songs) >= Double(all.count) * 0.6 else { return nil }
        return best.value.name
    }

    // MARK: The guess

    /// Where each song probably starts, or why not. `note` is for the diagnostics.
    public static func estimate(
        names: [String], videoTitle: String, duration: Double, source: any LyricsSource
    ) async -> (entries: [TrackList.Entry]?, note: String) {
        guard duration >= TrackList.shortestVideo, (3...100).contains(names.count) else { return (nil, "not a list this can use") }
        let items = items(from: names)
        var found: [[Match]] = []
        for item in items {
            found.append(await matches(for: item, source: source))
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
        let missingArtists = items.indices.filter { items[$0].artist == nil }.map { found[$0] }
        let shared = missingArtists.isEmpty ? nil : commonArtist(missingArtists, videoTitle: videoTitle)
        return place(items: items, found: found, sharedArtist: shared, duration: duration)
    }

    /// The arithmetic of the guess, apart from the network.
    static func place(items: [Item], found: [[Match]], sharedArtist: String?, duration: Double) -> (entries: [TrackList.Entry]?, note: String) {
        var lengths: [Double?] = []
        var artists: [String?] = []
        for (index, item) in items.enumerated() {
            let wantedArtist = item.artist ?? sharedArtist
            artists.append(wantedArtist)
            guard let wantedArtist else { lengths.append(nil); continue }
            let key = YouTubeTitle.key(wantedArtist)
            let same = found[index].filter { match in
                let other = YouTubeTitle.key(match.artist)
                return !other.isEmpty && (other == key || other.contains(key) || key.contains(other))
            }
            lengths.append(median(same.map(\.duration)))
        }
        let known = lengths.compactMap { $0 }
        guard known.count >= max(3, (items.count * 3 + 3) / 4) else {
            return (nil, "not split: the lengths of only \(known.count) of \(items.count) songs were found, and none can be guessed without them")
        }
        let average = known.reduce(0, +) / Double(known.count)
        let all = lengths.map { $0 ?? average }
        let total = all.reduce(0, +)
        let ratio = duration / total
        let shown = "the songs' lengths add up to \(Int(total.rounded())) s and the video is \(Int(duration.rounded())) s"
        // Videos often hold a little more than the songs: an intro, a pause between them. Up to about
        // a third over (or a fifth under) is still laid out, spread evenly, and said to be rough.
        guard ratio >= 0.80, ratio <= 1.30 else {
            return (nil, "not split: \(shown), too far apart to be these songs one after another")
        }
        let exact = ratio >= 0.94 && ratio <= 1.06
        var entries: [TrackList.Entry] = []
        var start = 0.0
        for (index, length) in all.enumerated() {
            let end = index == all.count - 1 ? duration : start + length * ratio
            let name = items[index].title
            let text = artists[index].map { "\($0) - \(name)" } ?? name
            entries.append(TrackList.Entry(start: start, end: end, text: text, estimated: true))
            start = end
        }
        if !exact {
            return (entries, "\(items.count) songs placed one after another by their lengths, stretched to fit (\(shown)); the lengths do not quite add up, so this is a rough guess and a song can start well away from where it is placed")
        }
        return (entries, "\(items.count) songs placed one after another by their lengths (\(shown)); this is a guess, a song can be a few seconds out")
    }
}
