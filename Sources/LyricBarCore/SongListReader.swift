// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// One song of a long video as its list names it.
public struct ListedSong: Equatable, Sendable {
    public var title: String
    /// Empty when nothing says who sings it.
    public var artist: String
    /// Other ways the line can be read, the likelier first.
    public var others: [YouTubeTitle.Guess]

    public init(title: String, artist: String, others: [YouTubeTitle.Guess] = []) {
        self.title = title
        self.artist = artist
        self.others = others
    }
}

/// Reads the songs of a list together instead of line by line.
///
/// One line alone does not say which side the singer is on: "sun kiss - tuide" and "aespa - Whiplash" look the same.
/// Twenty lines do: a singer comes back, several singers are joined by commas, and a version is written after a song.
/// People also number their lists without a dot, put a translation where a singer would be ("アドレナ - (Adrena)"),
/// and leave the singer out when the video is about one.
public enum SongListReader {
    public struct Reading: Equatable, Sendable {
        public var songs: [ListedSong]
        /// Whether the side the singer is on is plain from the list itself.
        public var orderIsSure: Bool
        /// Whether the lines name singers at all.
        public var namesSingers: Bool
    }

    private static let separators = [" - ", " – ", " — ", " ‐ ", " − ", "－", "—", " | ", "｜", "|", "＿", " _ ", " / ", "／", " ~ ", " • ", " · ", "・・", " by "]

    public static func read(_ names: [String], videoTitle: String, channel: String = "") -> Reading {
        var lines = names.map(clean)
        lines = withoutNumbers(lines)
        let total = Double(max(1, lines.count))
        func share(_ test: (String) -> Bool) -> Double { Double(lines.filter(test).count) / total }

        // "Singer《Song》" says it all by itself.
        let boxed = lines.map(boxedSong)
        if Double(boxed.compactMap { $0 }.count) >= total * 0.5 {
            let songs = zip(lines, boxed).map { line, box in box.map { ListedSong(title: $0.title, artist: $0.artist) } ?? single(line) }
            return Reading(songs: songs, orderIsSure: true, namesSingers: songs.contains { !$0.artist.isEmpty })
        }

        // The mark most lines are divided by. Of two in every line ("Song＿Singer / Singer"), the one that comes first.
        var best: (mark: String, share: Double, place: Double)?
        for mark in separators {
            let with = lines.filter { $0.contains(mark) }
            let part = Double(with.count) / total
            guard part >= 0.5 else { continue }
            let place = with.map { Double($0.distance(from: $0.startIndex, to: $0.range(of: mark)!.lowerBound)) }.reduce(0, +) / Double(with.count)
            if best == nil || part > best!.share + 0.15 || (part > best!.share - 0.15 && place < best!.place) { best = (mark, part, place) }
        }
        guard let mark = best?.mark else { return undivided(lines, videoTitle: videoTitle) }

        var pairs: [(left: String, right: String)?] = lines.map { line in
            guard let at = line.range(of: mark) else { return nil }
            let left = trim(String(line[..<at.lowerBound])), right = trim(String(line[at.upperBound...]))
            return left.isEmpty || right.isEmpty ? nil : (left, right)
        }
        let halves = pairs.compactMap { $0 }
        guard !halves.isEmpty else { return undivided(lines, videoTitle: videoTitle) }

        // "アドレナ - (Adrena)": the name again in another language.
        if Double(halves.filter { isBoxedWhole($0.right) }.count) >= Double(halves.count) * 0.6 {
            let songs = zip(lines, pairs).map { line, pair -> ListedSong in
                guard let pair else { return single(line) }
                let other = trim(String(pair.right.dropFirst().dropLast()))
                return ListedSong(title: pair.left, artist: "", others: [YouTubeTitle.Guess(title: other, artist: "")])
            }
            return Reading(songs: songs, orderIsSure: true, namesSingers: false)
        }
        // A line divided by another mark than the rest of its list.
        for i in lines.indices where pairs[i] == nil {
            for other in separators where other != mark {
                guard let at = lines[i].range(of: other) else { continue }
                let left = trim(String(lines[i][..<at.lowerBound])), right = trim(String(lines[i][at.upperBound...]))
                if !left.isEmpty, !right.isEmpty { pairs[i] = (left, right); break }
            }
        }

        let lean = singerLean(left: halves.map(\.left), right: halves.map(\.right), videoTitle: videoTitle)
        let singerFirst = mark == " by " ? false : lean >= 0
        let sure = mark == " by " || abs(lean) >= 0.35
        let songs = zip(lines, pairs).map { line, pair -> ListedSong in
            guard let pair else { return single(line) }
            let (song, singer) = singerFirst ? (pair.right, pair.left) : (pair.left, pair.right)
            return ListedSong(title: song, artist: singer, others: [YouTubeTitle.Guess(title: singer, artist: song, splitFromTitle: true)])
        }
        return Reading(songs: songs, orderIsSure: sure, namesSingers: true)
    }

    /// The same list read with singer and song the other way round.
    static func swapped(_ reading: Reading) -> Reading {
        var out = reading
        out.songs = reading.songs.map { song in
            guard !song.artist.isEmpty else { return song }
            return ListedSong(title: song.artist, artist: song.title, others: [YouTubeTitle.Guess(title: song.title, artist: song.artist, splitFromTitle: true)])
        }
        return out
    }

    // MARK: One line

    private static let timeAtEnd = try! NSRegularExpression(pattern: #"\s*[\(\[（【~\-–—]*\s*(\d{1,2}:)?\d{1,3}:[0-5]\d\s*[\)\]）】]*\s*$"#)
    private static let brackets: [(Character, Character)] = [("(", ")"), ("（", "）"), ("[", "]"), ("【", "】"), ("「", "」"), ("『", "』")]

    static func clean(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\u{3000}", with: " ").replacingOccurrences(of: "\u{200B}", with: "")
        let whole = NSRange(text.startIndex..., in: text)
        text = timeAtEnd.stringByReplacingMatches(in: text, range: whole, withTemplate: "")
        // Emoji, bullets and notes in front.
        while let first = text.first, !(first.isLetter || first.isNumber || "([（【「『《\"“'#=".contains(first)) { text.removeFirst() }
        while let last = text.last, !(last.isLetter || last.isNumber || last.isPunctuation) { text.removeLast() }
        // "K!ll Bill" is written so to get past a filter; P!nk is her name.
        if text.contains("!"), text.range(of: "p!nk", options: .caseInsensitive) == nil {
            text = text.replacingOccurrences(of: #"(?<=\p{L})!(?=\p{L})"#, with: "i", options: .regularExpression)
        }
        return trim(text)
    }

    private static func trim(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—|｜•·")))
    }

    private static func isBoxedWhole(_ text: String) -> Bool {
        brackets.contains { text.first == $0.0 && text.last == $0.1 } && text.count > 2
    }

    /// "1 Song", "2 Song", "3 Song": a number that only counts.
    static func withoutNumbers(_ lines: [String]) -> [String] {
        let parts = lines.map { line -> (Int, String)? in
            let digits = line.prefix { $0.isNumber || $0 == "#" }
            guard !digits.isEmpty, digits.count <= 3, let value = Int(digits.filter(\.isNumber)) else { return nil }
            let rest = line.dropFirst(digits.count)
            guard let next = rest.first, next == " " || ".)]、:-–".contains(next) else { return nil }
            return (value, trim(String(rest.drop { " .)]、:-–".contains($0) })))
        }
        var counting = 0
        for i in parts.indices.dropFirst() { if let a = parts[i - 1], let b = parts[i], b.0 == a.0 + 1 { counting += 1 } }
        guard lines.count >= 3, Double(counting) >= Double(lines.count - 1) * 0.6 else { return lines }
        return zip(lines, parts).map { line, part in part.map(\.1).flatMap { $0.isEmpty ? nil : $0 } ?? line }
    }

    private static func boxedSong(_ line: String) -> (title: String, artist: String)? {
        for (open, close) in [("《", "》"), ("「", "」"), ("『", "』")] {
            guard let a = line.range(of: open), let b = line.range(of: close, range: a.upperBound..<line.endIndex) else { continue }
            let song = trim(String(line[a.upperBound..<b.lowerBound]))
            let before = trim(String(line[..<a.lowerBound])), after = trim(String(line[b.upperBound...]))
            guard !song.isEmpty else { continue }
            return (song, before.isEmpty ? after : before)
        }
        return nil
    }

    private static func single(_ line: String) -> ListedSong {
        let guess = YouTubeTitle.parse(title: line, channel: "")
        return ListedSong(title: guess.title.isEmpty ? line : guess.title, artist: guess.splitFromTitle ? guess.artist : "", others: wordSplits(line))
    }

    /// "KAN 愛は勝つ", "Dua Lipa Levitating": nothing divides them, so every place they could divide.
    private static func wordSplits(_ line: String) -> [YouTubeTitle.Guess] {
        let words = line.split(separator: " ").map(String.init)
        guard (2...8).contains(words.count) else { return [] }
        var out: [YouTubeTitle.Guess] = []
        for cut in 1...min(3, words.count - 1) {
            out.append(.init(title: words[cut...].joined(separator: " "), artist: words[..<cut].joined(separator: " "), splitFromTitle: true))
        }
        out.append(.init(title: words.dropLast().joined(separator: " "), artist: words[words.count - 1], splitFromTitle: true))
        return out
    }

    // MARK: The whole list

    /// Lines with nothing between singer and song.
    private static func undivided(_ lines: [String], videoTitle: String) -> Reading {
        // "Taylor Swift Cardigan", "Taylor Swift Shake It Off": what most lines start with is the singer.
        let words = lines.map { $0.split(separator: " ").map(String.init) }
        var common: [String] = []
        while common.count < 5 {
            var votes: [String: Int] = [:]
            for line in words where line.count > common.count + 1 && Array(line.prefix(common.count)) == common { votes[line[common.count], default: 0] += 1 }
            guard let top = votes.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }), lines.count >= 3,
                  Double(top.value) >= Double(lines.count) * 0.6 else { break }
            common.append(top.key)
        }
        let singer = common.joined(separator: " ")
        if singer.count >= 2 {
            let songs = zip(lines, words).map { line, parts -> ListedSong in
                guard Array(parts.prefix(common.count)) == common, parts.count > common.count else { return single(line) }
                return ListedSong(title: parts[common.count...].joined(separator: " "), artist: singer)
            }
            return Reading(songs: songs, orderIsSure: true, namesSingers: true)
        }
        return Reading(songs: lines.map(single), orderIsSure: true, namesSingers: false)
    }

    private static let versionWords = ["remix", "slowed", "reverb", "sped up", "live", "acoustic", "version", "ver.", "cover", "feat", "ft.", "remaster", "inst", "ost", "prod"]

    /// Above zero when the singers stand on the left, below when they stand on the right.
    static func singerLean(left: [String], right: [String], videoTitle: String) -> Double {
        func likeSingers(_ side: [String]) -> Double {
            let count = Double(side.count)
            guard count > 0 else { return 0 }
            let keys = side.map(YouTubeTitle.key)
            var seen: [String: Int] = [:]
            for key in keys { seen[key, default: 0] += 1 }
            // A singer comes back. (So does a song with its remixes, but less.)
            let back = Double(keys.filter { (seen[$0] ?? 0) > 1 }.count) / count
            func share(_ test: (String) -> Bool) -> Double { Double(side.filter(test).count) / count }
            let joined = share { text in
                let bare = text.replacingOccurrences(of: #"[\(\[（【].*?[\)\]）】]"#, with: "", options: .regularExpression)
                return [", ", " & ", " x ", "、", " / ", " feat", " ft"].contains { bare.lowercased().contains($0) }
            }
            let versions = share { text in
                guard let open = text.firstIndex(where: { "([（【".contains($0) }) else { return false }
                let inside = text[open...].lowercased()
                return versionWords.contains { inside.contains($0) }
            }
            let title = YouTubeTitle.key(videoTitle)
            let inTitle = Double(keys.filter { $0.count >= 4 && title.contains($0) }.count) / count
            // Song names are longer than singers' and hold small words.
            let small = share { text in
                let words = text.lowercased().split(separator: " ")
                return words.count >= 3 || words.contains { ["the", "my", "you", "i", "me", "it", "is", "in", "on", "to", "your", "love"].contains($0) }
            }
            return 1.6 * back + 1.2 * joined - 1.2 * versions + 0.5 * inTitle - 0.5 * small
        }
        return likeSingers(left) - likeSingers(right)
    }

    // MARK: With the lyric database's help

    /// What the list leaves open, settled by asking about a few of its songs: which side the singer is on, and who sings
    /// when no line says so.
    public static func settle(_ reading: Reading, videoTitle: String, channel: String, source: any LyricsSource) async -> Reading {
        var out = reading
        if reading.namesSingers, !reading.orderIsSure {
            let some = sample(reading.songs.filter { !$0.artist.isEmpty }, 4)
            var asWritten = 0, otherWay = 0
            for song in some {
                if await holds(song.title, song.artist, source) { asWritten += 1 }
                if await holds(song.artist, song.title, source) { otherWay += 1 }
                if abs(asWritten - otherWay) >= 2 { break }
            }
            if otherWay > asWritten { out = swapped(reading) }
            out.orderIsSure = asWritten != otherWay
        }
        let nameless = out.songs.indices.filter { out.songs[$0].artist.isEmpty }
        guard Double(nameless.count) >= Double(out.songs.count) * 0.6, nameless.count >= 3 else { return out }
        // "Madis - Elements of Life (Full Album 2025)" says whose songs they are.
        if videoTitle.range(of: #"(?i)full\s+album|全專輯|全专辑|フルアルバム"#, options: .regularExpression) != nil {
            let guess = YouTubeTitle.parse(title: videoTitle, channel: channel)
            if guess.splitFromTitle, !guess.artist.isEmpty {
                for i in nameless { out.songs[i].artist = guess.artist }
                out.namesSingers = true
                return out
            }
        }
        let some = sample(nameless.map { out.songs[$0] }, 5)
        for singer in singersNamed(in: videoTitle, channel: channel) {
            var hits = 0
            for (asked, song) in some.enumerated() {
                if await holds(song.title, singer, source) { hits += 1 }
                if hits >= 2 { break }
                if asked >= 2, hits == 0 { break }
            }
            if hits >= 2 {
                for i in nameless { out.songs[i].artist = singer }
                out.namesSingers = true
                break
            }
        }
        return out
    }

    private static func sample(_ songs: [ListedSong], _ count: Int) -> [ListedSong] {
        guard songs.count > count else { return songs }
        return (0..<count).map { songs[(2 * $0 + 1) * songs.count / (2 * count)] }
    }

    private static func holds(_ title: String, _ artist: String, _ source: any LyricsSource) async -> Bool {
        let plain = TrackQuery(title: title, artist: artist, album: "", duration: 0).cleaned()
        var ways = [(plain.title, plain.artist)]
        if ChineseScript.containsHan(title + artist) {
            for direction in [ChineseScript.Direction.toSimplified, .toTraditional] {
                let way = (ChineseScript.convert(plain.title, direction), ChineseScript.convert(plain.artist, direction))
                if !ways.contains(where: { $0 == way }) { ways.append(way) }
            }
        }
        let wantedTitle = ChineseScript.matchKey(plain.title), wantedArtist = ChineseScript.matchKey(plain.artist)
        guard !wantedTitle.isEmpty, wantedArtist.count >= 2 else { return false }
        for (t, a) in ways.prefix(2) {
            guard let found = try? await source.search(title: t, artist: a, query: nil) else { continue }
            let same = found.contains { record in
                let name = ChineseScript.matchKey(record.trackName ?? ""), by = ChineseScript.matchKey(record.artistName ?? "")
                return (name.hasPrefix(wantedTitle) || wantedTitle.hasPrefix(name) && name.count >= 2) && (by.contains(wantedArtist) || wantedArtist.contains(by) && by.count >= 2)
            }
            if same { return true }
        }
        return false
    }

    private static let notNames: Set<String> = [
        "playlist", "best", "songs", "song", "of", "the", "greatest", "hits", "hit", "top", "mix", "full", "album", "all", "collection", "music", "new", "medley",
        "精選", "精选", "歌單", "歌单", "合集", "串燒", "串烧", "金曲", "經典", "经典", "歌曲", "歌", "好聽", "好听", "メドレー", "ベスト", "全曲", "曲", "最新", "神曲", "高音質", "高音质", "經典歌曲",
    ]

    /// Names a title may hold, the likeliest first: its words up to where it starts to describe itself.
    static func singersNamed(in title: String, channel: String) -> [String] {
        var out: [String] = []
        func add(_ name: String) {
            let text = trim(name)
            let key = YouTubeTitle.key(text)
            guard key.count >= 2, text.count <= 30, !notNames.contains(text.lowercased()), !out.contains(where: { YouTubeTitle.key($0) == key }) else { return }
            out.append(text)
        }
        // "Best of Taylor Swift Playlist", "Best Songs Of YOASOBI"
        if let of = title.range(of: #"(?i)\b(best|songs|hits|music|playlist|collection)\s+(songs\s+|hits\s+)?(of|by)\s+"#, options: .regularExpression) {
            add(words(title[of.upperBound...]).prefix { !notNames.contains($0.lowercased()) }.prefix(4).joined(separator: " "))
        }
        var flat = title
        for mark in "【】「」『』《》()（）[]|｜🎵🎧~～／/•·:：,，、!！?？\"“”" { flat = flat.replacingOccurrences(of: String(mark), with: "\n") }
        for dash in [" - ", " – ", " — "] { flat = flat.replacingOccurrences(of: dash, with: "\n") }
        for part in flat.components(separatedBy: "\n").prefix(8) {
            let all = words(Substring(part))
            let head = Array(all.drop { notNames.contains($0.lowercased()) || $0.allSatisfy(\.isNumber) }.prefix { !notNames.contains($0.lowercased()) })
            guard !head.isEmpty else { continue }
            if ChineseScript.containsHan(head[0]) { add(shortName(head[0])) }
            if head.count <= 4 { add(head.joined(separator: " ")) }
            if head.count > 1, head[0].count >= 3 { add(head[0]) }
        }
        add(YouTubeTitle.cleanChannel(channel))
        return Array(out.prefix(6))
    }

    /// "周杰倫最好聽的20首歌曲" starts with a name of two to four characters, ended by a word that describes it.
    private static func shortName(_ text: String) -> String {
        var end = text.endIndex
        for word in ["最", "好聽", "好听", "精選", "精选", "經典", "经典", "歌曲", "演唱會", "演唱会", "合集", "金曲", "串燒", "串烧", "的", "熱門", "热门", "の", "曲", "全曲", "神曲", "メドレー", "ベスト"] {
            if let at = text.range(of: word), at.lowerBound > text.startIndex, at.lowerBound < end { end = at.lowerBound }
        }
        return String(text[..<end])
    }

    private static func words(_ text: Substring) -> [String] {
        text.split(whereSeparator: { $0 == " " || $0 == "\u{3000}" }).map(String.init).filter { $0.contains { $0.isLetter || $0.isNumber } }
    }
}

extension LyricsProvider {
    /// Lyrics for one song of a long video. `length` is how long the list says it plays, which can be far from the
    /// recording's own (a fade into the next song, a mix that plays half of it, a last song that runs to the end of the
    /// video). So the names decide, and the length the song has on Apple Music chooses among the copies.
    public func lookupListed(
        _ song: ListedSong,
        line: String,
        videoTitle: String,
        length: TimeInterval,
        first: (any FallbackLyricsSource)? = nil,
        extra: (any FallbackLyricsSource)? = nil,
        words: [any FallbackLyricsSource] = [],
        names: AppleSongNames? = nil,
        early: (@Sendable (LRCLIBRecord) async -> Void)? = nil
    ) async throws -> (result: LookupResult, song: ListedSong) {
        var trace: [String] = []
        var failure: String?
        var best: (result: LookupResult, song: ListedSong)?
        /// How good an answer is: text only, timed by line, timed by word.
        func worth(_ record: LRCLIBRecord?) -> Int {
            guard let record else { return 0 }
            return !record.hasSynced ? 1 : WordTimingUpgrade.hasWords(record) ? 3 : 2
        }
        /// Looks one reading up and keeps it when it beats what is there. True when there is nothing better to look for.
        func look(_ title: String, _ artist: String, _ seconds: Double, guessed: Bool) async throws -> Bool {
            let query = TrackQuery(title: title, artist: artist, album: "", duration: seconds)
            var found = try await lookup(query, first: first, extra: extra, words: words.first, moreWords: Array(words.dropFirst()), names: names, isVideo: false, anyLength: true, early: early)
            trace.append("as \"\(title)\" by \"\(artist.isEmpty ? "?" : artist)\", \(Int(seconds)) s:")
            trace += found.trace.map { "  " + $0 }
            failure = failure ?? found.failure
            if let record = found.record, !artist.isEmpty && Self.isBySomeoneElse(record, than: artist) || Self.isAnotherSong(record, than: title) {
                trace.append("  not used: \"\(record.trackName ?? "?")\" by \"\(record.artistName ?? "?")\" is not what the list names")
                return worth(best?.result.record) == 3
            }
            guard let record = found.record, worth(record) > worth(best?.result.record) else { return worth(best?.result.record) == 3 }
            // The recording is known but not played in full here: its times hold from the song's start.
            if guessed { found.studioOnly = true }
            best = (found, ListedSong(title: title, artist: artist.isEmpty ? record.artistName ?? "" : artist))
            return worth(record) == 3
        }
        func answer(_ other: LookupResult? = nil) -> (result: LookupResult, song: ListedSong) {
            var out = best ?? (other ?? LookupResult(record: nil, failure: failure, trace: []), song)
            out.result.trace = trace
            if out.result.record == nil { out.result.failure = out.result.failure ?? failure }
            return out
        }

        let changedSpeed = SpeedVariant.claim(in: line) ?? SpeedVariant.claim(in: videoTitle)
        var own: TrackQuery?
        if let names, changedSpeed == nil {
            own = await names.recording(title: song.title, artist: song.artist, line: line, length: length)
            if let own { trace.append("on Apple Music: \"\(own.title)\" by \"\(own.artist)\", \(Int(own.duration)) s") }
        }
        if let own {
            let differs = abs(own.duration - length) > 12
            // A little longer or shorter than the recording on Apple Music: a copy as long as the list says is the better one.
            if !differs, abs(own.duration - length) > 3 {
                _ = try await look(song.artist.isEmpty ? own.title : song.title, song.artist.isEmpty ? own.artist : song.artist, length, guessed: false)
                if let record = best?.result.record, worth(record) >= 2, abs((record.duration ?? 0) - length) <= 3 { return answer() }
            }
            // Under the names on the list first, when it gives both: they are written the way people there write them.
            if !song.artist.isEmpty, try await look(song.title, song.artist, own.duration, guessed: differs) { return answer() }
            if try await look(own.title, own.artist, own.duration, guessed: differs) { return answer() }
        }
        if worth(best?.result.record) < 2 {
            var readings: [YouTubeTitle.Guess] = [.init(title: song.title, artist: song.artist)]
            if song.artist.isEmpty { readings = song.others.filter { !$0.artist.isEmpty }.prefix(3) + readings } else { readings += song.others.prefix(1) }
            for reading in readings where length < 900 {
                if try await look(reading.title, reading.artist, length, guessed: false) || worth(best?.result.record) == 2 { break }
            }
        }
        if worth(best?.result.record) >= 2 { return answer() }

        // Played in part here, and Apple Music said nothing: the length most copies of it have.
        if own == nil {
            let named = song.artist.isEmpty ? Array(song.others.filter { !$0.artist.isEmpty }.prefix(2)) : [.init(title: song.title, artist: song.artist)]
            for guess in named {
                guard let full = await usualLength(of: guess.title, by: guess.artist), abs(full - length) > 4 else { continue }
                trace.append("most copies of \"\(guess.title)\" by \"\(guess.artist)\" are \(Int(full)) s long")
                _ = try await look(guess.title, guess.artist, full, guessed: true)
                if worth(best?.result.record) >= 2 { return answer() }
            }
        }

        // By its name, wherever that stands in the line.
        var said = song.artist.isEmpty || line.contains(song.artist) ? line : song.artist + " - " + line
        if SpeedVariant.claim(in: said) == nil, changedSpeed != nil { said += " (slowed)" }
        let text = YouTubeTitle.VideoText(title: said, channel: song.artist)
        let query = TrackQuery(title: song.title, artist: song.artist, album: "", duration: length)
        let again = try await lookupVideo(text, query: query, words: words, names: nil)
        trace += again.trace
        if let record = again.record, record.hasSynced {
            if Self.isListed(record, song, length: length) {
                best = (again, ListedSong(title: song.title, artist: song.artist.isEmpty ? record.artistName ?? "" : song.artist))
                return answer()
            }
            trace.append("  not used: \"\(record.trackName ?? "?")\" by \"\(record.artistName ?? "?")\" is not the song on the list")
        }
        // A cover, slowed or not, is sung to the same words as the song everyone knows by that name.
        let bare = SpeedVariant.plainTitle(song.title)
        if let names, changedSpeed != nil || YouTubeTitle.isPerformance(line) || YouTubeTitle.isPerformance(videoTitle) || ChineseScript.containsHan(bare) && bare.count >= 4,
           bare.split(separator: " ").count >= 2 || ChineseScript.containsHan(bare),
           let known = await names.singers(of: SpeedVariant.plainTitle(song.title), length: length).first {
            trace.append("a cover or another version: the words of \"\(known.title)\" by \"\(known.artist)\"")
            if let full = await names.recording(title: known.title, artist: known.artist, line: "", length: length) {
                _ = try await look(full.title, full.artist, full.duration, guessed: true)
            }
        }
        return answer(LookupResult(record: nil, failure: again.failure, trace: []))
    }

    /// How long most copies of a song are in the lyric database.
    private func usualLength(of title: String, by artist: String) async -> Double? {
        // Of "中山美穂&WANDS" one is enough to ask for.
        let singer = artist.components(separatedBy: CharacterSet(charactersIn: "&,、，/＆")).first?.trimmingCharacters(in: .whitespaces) ?? artist
        let asked = TrackQuery(title: SpeedVariant.plainTitle(title), artist: singer, album: "", duration: 0).cleaned()
        guard let found = try? await client.search(title: asked.title, artist: asked.artist, query: nil) else { return nil }
        let wanted = ChineseScript.matchKey(asked.title)
        let lengths = found.filter { $0.hasSynced && !Self.isBySomeoneElse($0, than: singer) && ChineseScript.matchKey($0.trackName ?? "").hasPrefix(wanted) }
            .compactMap(\.duration).filter { $0 > 60 }
        func near(_ length: Double) -> Int { lengths.filter { abs($0 - length) <= 2 }.count }
        return lengths.max { near($0) < near($1) }
    }

    /// Whether a record's name has nothing to do with the one asked for. One in Chinese or Japanese and the other in
    /// Latin letters says nothing.
    static func isAnotherSong(_ record: LRCLIBRecord, than title: String) -> Bool {
        let wanted = ChineseScript.matchKey(SpeedVariant.plainTitle(title)), name = ChineseScript.matchKey(record.trackName ?? "")
        guard wanted.count >= 2, name.count >= 2, !wanted.contains(name), !name.contains(wanted) else { return false }
        func isLatin(_ text: String) -> Bool { text.unicodeScalars.allSatisfy { $0.value < 0x250 } }
        guard isLatin(wanted) == isLatin(name) else { return false }
        func pairs(_ text: String) -> Set<String> { let c = Array(text); return Set((1..<c.count).map { String(c[($0 - 1)...$0]) }) }
        let a = pairs(wanted), b = pairs(name)
        return Double(a.intersection(b).count) < 0.3 * Double(min(a.count, b.count))
    }

    /// "Jhené Aiko" and "Jhene Aiko" are one singer.
    static func nameKey(_ name: String) -> String {
        ChineseScript.matchKey(name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US")))
    }

    /// Whether a record names a plainly different singer. One name in Chinese characters and the other in Latin letters
    /// says nothing: many singers have both.
    static func isBySomeoneElse(_ record: LRCLIBRecord, than artist: String) -> Bool {
        guard let by = record.artistName, !by.isEmpty else { return false }
        let wanted = Self.nameKey(artist), name = Self.nameKey(by)
        guard wanted.count >= 2, name.count >= 2, !wanted.contains(name), !name.contains(wanted) else { return false }
        func isPlainLatin(_ text: String) -> Bool { text.unicodeScalars.allSatisfy { $0.value < 0x250 } }
        func isHan(_ text: String) -> Bool { text.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) } }
        guard isPlainLatin(wanted) && isPlainLatin(name) || isHan(wanted) && isHan(name) else { return false }
        let ours = AMLLIndex.artistKeys(artist).map(Self.nameKey), theirs = AMLLIndex.artistKeys(by).map(Self.nameKey)
        return !ours.contains { a in a.count >= 2 && theirs.contains { b in b.count >= 2 && (a.contains(b) || b.contains(a)) } }
    }

    /// Whether a record found by its name alone is the song a list names: the same name, and the singer the list gives.
    static func isListed(_ record: LRCLIBRecord, _ song: ListedSong, length: Double) -> Bool {
        func plain(_ title: String) -> String { ChineseScript.matchKey(SpeedVariant.plainTitle(TrackQuery(title: title, artist: "", album: "", duration: 0).cleaned().title)) }
        let wanted = plain(song.title), name = plain(record.trackName ?? "")
        guard !wanted.isEmpty, !name.isEmpty else { return false }
        if song.artist.isEmpty {
            return (name == wanted || wanted.contains(name) && name.count * 2 >= wanted.count) && abs((record.duration ?? 0) - length) <= 3
        }
        guard name == wanted || name.hasPrefix(wanted) || wanted.hasPrefix(name) && name.count * 3 >= wanted.count * 2 else { return false }
        let singer = ChineseScript.matchKey(song.artist)
        return YouTubeTitle.artistKeys(of: record.artistName ?? "").contains { key in
            let other = ChineseScript.matchKey(key)
            return other.count >= 2 && (singer.contains(other) || other.contains(singer))
        }
    }
}

extension SpeedVariant {
    private static let speedNote = try! NSRegularExpression(
        pattern: #"[\(\[（【]?\s*\b((super|ultra|slightly|perfectly)\s+)?(slowed|sped\s*up|speed\s*up|reverb(ed)?|nightcore|unreleased|extended)(\s*(\+|and|&|to|n|x)?\s*(slowed|reverb(ed)?|perfection|down))*\b\s*[\)\]）】]?"#,
        options: [.caseInsensitive])

    /// A title without the note that its speed was changed: "AURA (super slowed + reverb)" is "AURA".
    public static func plainTitle(_ title: String) -> String {
        let text = speedNote.stringByReplacingMatches(in: title, range: NSRange(title.startIndex..., in: title), withTemplate: " ")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—|")))
        return text.isEmpty ? title : text
    }
}

extension AppleSongNames {
    /// The recording a list names, with the length it really has. With no singer given, the best known song of that name
    /// whose length is not far from what the list says.
    public func recording(title: String, artist: String, line: String, length: Double) async -> TrackQuery? {
        let plain = TrackQuery(title: title, artist: artist, album: "", duration: length).cleaned()
        let asked = plain.title.replacingOccurrences(of: #"(?i)\s+(feat|ft)\.?\s.*$"#, with: "", options: .regularExpression)
        let query = TrackQuery(title: asked, artist: plain.artist, album: "", duration: length)
        let home = Self.store(for: TrackQuery(title: title + line, artist: artist, album: "", duration: 0))
        for country in home == "us" ? ["us"] : home == "tw" ? ["tw", "hk"] : [home] {
            guard let data = try? await fetchAnswer(Self.request(for: query, country: country)) else { continue }
            if let found = Self.recording(in: data, title: asked, artist: plain.artist, line: line, length: length) { return found }
        }
        return nil
    }

    static func recording(in data: Data, title: String, artist: String, line: String, length: Double) -> TrackQuery? {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        let wanted = ChineseScript.matchKey(title), singer = ChineseScript.matchKey(artist), whole = ChineseScript.matchKey(line)
        guard !wanted.isEmpty else { return nil }
        let copies = ["karaoke", "tribute", "instrumental", "lullaby", "made famous", "ringtone", "伴奏", "カラオケ", "オルゴール", "オフボーカル", "music box", "piano version"]
        var found: [(song: TrackQuery, rank: Double)] = []
        for (place, song) in answer.results.enumerated() {
            guard let name = song.trackName, let by = song.artistName, let own = song.trackTimeMillis.map({ $0 / 1000 }), own >= 45,
                  !copies.contains(where: { (name + " " + by).lowercased().contains($0) }) else { continue }
            let named = TrackQuery(title: name, artist: by, album: "", duration: own).cleaned()
            let key = ChineseScript.matchKey(named.title)
            guard !key.isEmpty else { continue }
            let singers = YouTubeTitle.artistKeys(of: by).map { ChineseScript.matchKey($0) }.filter { $0.count >= 2 }
            let gap = abs(own - length)
            if !singer.isEmpty {
                guard key == wanted, singers.contains(where: { singer.contains($0) || $0.contains(singer) }) else { continue }
            } else if key == wanted {
                // Any singer's: only when the lengths speak for it.
                guard gap <= max(12, 0.12 * length) else { continue }
            } else {
                // "KAN 愛は勝つ": the line holds both names.
                guard whole.count >= 4, key.count >= 2, whole.contains(key), singers.contains(where: whole.contains), !singers.contains(key) else { continue }
            }
            // Versions ("Live", "Remix") after the song itself; then the closest in length, then the best known.
            let version = ["live", "remix", "version", "acoustic", "mix)"].contains { name.lowercased().contains($0) } && !title.lowercased().contains("remix") ? 30.0 : 0
            found.append((named, min(gap, 40) + version + Double(place) * (singer.isEmpty ? 3 : 1)))
        }
        return found.min { $0.rank < $1.rank }?.song
    }
}

extension AppleSongNames {
    /// Who a song of this name is best known by, from Apple's public search: those whose recording is about this long first.
    public func singers(of title: String, length: Double) async -> [TrackQuery] {
        let query = TrackQuery(title: title, artist: "", album: "", duration: length)
        guard !title.isEmpty, let data = try? await fetchAnswer(Self.request(for: query, country: Self.store(for: query))) else { return [] }
        return Self.singers(in: data, title: title, length: length)
    }

    static func singers(in data: Data, title: String, length: Double) -> [TrackQuery] {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return [] }
        let wanted = ChineseScript.matchKey(TrackQuery(title: title, artist: "", album: "", duration: 0).cleaned().title)
        let copies = ["karaoke", "tribute", "cover", "instrumental", "lullaby", "piano", "made famous", "ringtone", "伴奏", "カラオケ", "オルゴール"]
        var near: [TrackQuery] = [], far: [TrackQuery] = []
        for song in answer.results {
            guard let name = song.trackName, let by = song.artistName, let own = song.trackTimeMillis.map({ $0 / 1000 }) else { continue }
            let named = TrackQuery(title: name, artist: by, album: "", duration: length).cleaned()
            guard !wanted.isEmpty, ChineseScript.matchKey(named.title) == wanted, !copies.contains(where: { (name + " " + by).lowercased().contains($0) }) else { continue }
            guard !(near + far).contains(where: { ChineseScript.matchKey($0.artist) == ChineseScript.matchKey(named.artist) }) else { continue }
            if abs(own - length) <= 6 { near.append(named) } else { far.append(named) }
        }
        return Array((near + far).prefix(2))
    }
}
