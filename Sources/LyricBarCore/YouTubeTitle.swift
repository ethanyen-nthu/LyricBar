// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// A song and artist guessed from what a YouTube video is called and who uploaded it.
/// Video titles are written for people, not for lyric databases: "Artist - Song (Official
/// Video) [4K]", "周杰倫【七里香】Official MV", a channel called "Artist - Topic".
public enum YouTubeTitle {
    public struct Guess: Equatable, Sendable {
        public var title: String
        public var artist: String
        /// True when both parts came out of the video title ("Artist - Song"), which can be
        /// written the other way round.
        public var splitFromTitle: Bool

        public init(title: String, artist: String, splitFromTitle: Bool = false) {
            self.title = title
            self.artist = artist
            self.splitFromTitle = splitFromTitle
        }
    }

    /// YouTube Music shows the song and its artists in the player bar: the byline reads
    /// "Artist • Album • 2019", or "Artist • 3.4M views • 120K likes" for a video.
    public static func fromMusicBar(title: String, byline: String) -> Guess? {
        var song = tidy(removeNoise(from: title))
        guard !song.isEmpty else { return nil }
        // What somebody uploaded, and not a release: "K.D 翻唱《Song》【a line of it】Cover Artist" sets the song's name apart.
        if musicBarAlbum(byline: byline) == nil, let named = bracketedSong(in: song)?.title { song = named }
        let artist = byline
            .components(separatedBy: "•")
            .first
            .map(tidy) ?? ""
        return Guess(title: song, artist: artist)
    }

    /// The album in "Artist • Album • 2019". Only a song has one there: what plays is the recording itself, as long as it is
    /// everywhere else, and not a video of it.
    public static func musicBarAlbum(byline: String) -> String? {
        let parts = byline.components(separatedBy: "•").map(tidy)
        guard parts.count >= 3, let year = parts.last, year.count == 4, let number = Int(year), (1900...2100).contains(number) else { return nil }
        let album = parts[parts.count - 2]
        return album.isEmpty ? nil : album
    }

    /// The song and artist for an ordinary YouTube video.
    public static func parse(title rawTitle: String, channel: String) -> Guess {
        let channelName = cleanChannel(withoutHashtags(channel))
        var text = removeNoise(from: rawTitle)
        text = removeTrailingLabels(from: text)
        text = tidy(removeLeadingLabel(from: tidy(text)))
        guard !text.isEmpty else { return Guess(title: tidy(rawTitle), artist: channelName) }

        // "Artist《Song》 description | programme | channel": the artist stands before the
        // brackets, and what follows is a description and the names of the show and channel.
        if let song = bracketedSong(in: text) {
            return Guess(title: song.title, artist: song.artist, splitFromTitle: true)
        }

        // "Artist【Song】" or "Artist《Song》": the bracket holds the song.
        if let split = splitAtContainer(text) {
            return Guess(title: split.title, artist: split.artist.isEmpty ? channelName : split.artist, splitFromTitle: !split.artist.isEmpty)
        }

        // "Artist 'Song'": the song stands in quotes at the end, the artist before it.
        if let quoted = quotedSong(in: text) {
            return Guess(title: quoted.title, artist: quoted.artist, splitFromTitle: true)
        }

        // "Artist - Song". Either order is seen; the uploader's name settles it when it can.
        for separator in [" - ", " – ", " — ", " ‐ ", " | ", "｜", " ~ "] {
            guard let range = text.range(of: separator) else { continue }
            let left = unwrap(tidy(String(text[..<range.lowerBound])))
            // After a bar come the programme and channel names ("Artist - Song | Show | Channel"),
            // unless the bar itself is the separator.
            let rest = String(text[range.upperBound...])
            let right = unwrap(tidy(separator.contains("|") || separator.contains("｜") ? rest : barHead(rest)))
            guard !left.isEmpty, !right.isEmpty else { continue }
            if !channelName.isEmpty, matches(right, channelName), !matches(left, channelName) {
                return Guess(title: left, artist: right, splitFromTitle: true)
            }
            return Guess(title: right, artist: left, splitFromTitle: true)
        }
        // "Song by Artist", when the uploader is the artist.
        if let range = text.range(of: " by ", options: .caseInsensitive) {
            let left = unwrap(tidy(String(text[..<range.lowerBound])))
            let right = unwrap(tidy(String(text[range.upperBound...])))
            if !left.isEmpty, key(right).count >= 4, !channelName.isEmpty, matches(right, channelName) {
                return Guess(title: left, artist: right, splitFromTitle: true)
            }
        }
        return Guess(title: unwrap(text), artist: channelName)
    }

    // MARK: Candidates and checking

    /// What a video shows: its title and the name of the channel that uploaded it.
    public struct VideoText: Equatable, Sendable {
        public var title: String
        public var channel: String
        /// The one or two songs YouTube itself lists under the video's description (its music section). That is
        /// YouTube saying which recording is in the video, whatever the title says. Empty when it lists none, or
        /// a long list (a compilation, a mix), which says nothing about any one song.
        public var music: [ShelfSong]

        public init(title: String, channel: String, music: [ShelfSong] = []) {
            self.title = title
            self.channel = channel
            self.music = music
        }
    }

    /// A title is written for people, so no single rule reads every one. This lists the
    /// plausible readings as a song and an artist, the likeliest first: the usual guess, the
    /// same with the sides swapped, every neighbouring pair of the pieces the title is made of
    /// ("Artist | Song | Show | Channel" in either order), each piece alone with the channel as
    /// the artist, and "Artist Song" split after its first word. None of them has to be right:
    /// the lyric database decides, by what it holds (`score`).
    public static func candidates(_ video: VideoText) -> [Guess] {
        let channelName = cleanChannel(video.channel)
        let primary = parse(title: video.title, channel: video.channel)
        var list: [Guess] = [primary]
        // "周杰倫 Jay Chou【楓Maple Leaf】": the lyrics are filed under 楓 by 周杰倫, without the translation.
        let short = Guess(title: TrackQuery.cjkWords(primary.title) ?? primary.title,
                          artist: TrackQuery.cjkWords(primary.artist) ?? primary.artist, splitFromTitle: primary.splitFromTitle)
        if short.title != primary.title { list.append(short) }
        // "我走後 (煙嗓版)4K如果離開以後 得到的會是什麼": the song, a note about this version, and a line of the lyrics.
        if ChineseScript.containsHan(primary.title), let open = primary.title.firstIndex(where: { "(（【[".contains($0) }), let last = primary.title.last, !")）】]".contains(last) {
            let head = tidy(String(primary.title[..<open]))
            if key(head).count >= 2 { list.append(Guess(title: head, artist: primary.artist, splitFromTitle: primary.splitFromTitle)) }
        }
        // The song YouTube says is in the video comes straight after the usual reading of the title.
        for song in video.music where !song.title.isEmpty { list.append(Guess(title: song.title, artist: song.artist)) }
        if !primary.artist.isEmpty { list.append(Guess(title: primary.artist, artist: primary.title, splitFromTitle: true)) }

        let channelKey = key(channelName)
        let parts = pieces(of: video.title).filter { channelKey.isEmpty || key($0) != channelKey }
        for (index, part) in parts.prefix(4).enumerated() {
            list.append(Guess(title: part, artist: channelName))
            if index + 1 < parts.count, index < 3 {
                list.append(Guess(title: parts[index + 1], artist: part, splitFromTitle: true))
                list.append(Guess(title: part, artist: parts[index + 1], splitFromTitle: true))
            }
        }
        if let first = parts.first {
            let words = first.split(separator: " ").map(String.init)
            if (2...5).contains(words.count) {
                list.append(Guess(title: words.dropFirst().joined(separator: " "), artist: words[0], splitFromTitle: true))
                list.append(Guess(title: words.dropLast().joined(separator: " "), artist: words[words.count - 1], splitFromTitle: true))
            }
        }

        var seen = Set<String>()
        var out: [Guess] = []
        for guess in list where !guess.title.isEmpty {
            guard seen.insert(key(guess.title) + "|" + key(guess.artist)).inserted else { continue }
            out.append(guess)
            if out.count == 10 { break }
        }
        return out
    }

    /// Words and phrases from the title to look up as they are: whatever stands inside
    /// brackets first (that is where a song's name usually is), then each word group of the
    /// first piece, then the other pieces. A search for the song's name finds it however much
    /// is written around it; `score` then checks that it really is that song.
    public static func searchTexts(_ video: VideoText) -> [String] {
        let channelKey = key(cleanChannel(video.channel))
        let parts = pieces(of: video.title).filter { channelKey.isEmpty || key($0) != channelKey }
        var texts: [String] = []
        // Who else sings on it is no part of the song's name.
        if let first = parts.first.map({ $0.replacingOccurrences(of: #"\s*[\(\[（【]\s*(feat|ft|featuring|with)\b[^\)\]）】]*[\)\]）】]"#, with: "", options: [.regularExpression, .caseInsensitive]) }) {
            var inside: [String] = []
            var outside: [String] = []
            var current = ""
            var depth = 0
            let opens: Set<Character> = ["《", "「", "『", "【", "(", "（", "[", "“", "\""]
            let closes: Set<Character> = ["》", "」", "』", "】", ")", "）", "]", "”"]
            // A title in Chinese or Japanese is cut into clauses by its punctuation, not by spaces.
            let clauseStops: Set<Character> = ["！", "？", "，", "、", "。", "；", "：", "～", "…"]
            func flush() {
                let text = tidy(current)
                current = ""
                guard !text.isEmpty else { return }
                if depth > 0 { inside.append(text) } else { outside.append(text) }
            }
            for character in first {
                if opens.contains(character) {
                    flush(); depth += 1
                } else if closes.contains(character) {
                    flush(); depth = max(0, depth - 1)
                } else if character == " " || character == "\u{3000}" || clauseStops.contains(character) {
                    flush()
                } else {
                    current.append(character)
                }
            }
            flush()
            // "盗墓笔记·十年人间": the name with its series, and each half alone.
            let halves = outside.flatMap { $0.contains("·") ? $0.split(separator: "·").map(String.init) : [] }
            texts += inside + wordRuns(in: first) + outside + halves
        }
        texts += parts.dropFirst().prefix(2)
        var seen = Set<String>()
        return texts.filter { $0.count >= 2 && $0.count <= 60 && seen.insert($0.lowercased()).inserted }.prefix(6).map { $0 }
    }

    /// Two- and three-word runs of a title written with spaces and no separator, such as "Blinding Lights"
    /// and "Weeknd Blinding Lights" out of "The Weeknd Blinding Lights Live On The 2020 MTV VMAs". A search
    /// for a run finds the song, which a search for one word of it does not; `score` then checks the song's
    /// name really stands in the title. A run does not start or end with a small word ("the", "live").
    /// Nothing for titles in a script that is not cut at spaces, or with fewer than four words.
    static func wordRuns(in piece: String) -> [String] {
        guard !piece.unicodeScalars.contains(where: { $0.value >= 0x2E80 }) else { return [] }
        let words = piece.split(separator: " ").map(String.init)
        guard words.count >= 4 else { return [] }
        let small: Set<String> = ["the", "a", "an", "on", "at", "in", "of", "and", "by", "with", "for", "to", "from", "vs", "feat", "ft", "live",
                                  "official", "video", "audio", "lyrics", "lyric", "performance", "performs", "performing", "version", "full"]
        func plain(_ word: String) -> Bool { word.count >= 2 && !small.contains(word.lowercased()) }
        var runs: [String] = []
        for size in [2, 3] where words.count >= size {
            for start in 0...(words.count - size) {
                let run = words[start..<(start + size)]
                guard let head = run.first, let tail = run.last, plain(head), plain(tail) else { continue }
                runs.append(run.joined(separator: " "))
            }
        }
        return Array(runs.prefix(5))
    }

    /// What a record has to show before it can be the song in a video, whatever its length: its own
    /// track name stands in the title, a short name also has its artist in the title or the channel,
    /// and its lines do not run past its own length. Nil when it is not the song.
    private struct Identity {
        var length: Double
        var nameLength: Int
        var artistKnown: Bool
    }

    private static func identity(of record: LRCLIBRecord, in video: VideoText, textOnly: Bool = false) -> Identity? {
        if let found = identity(of: record, named: record.trackName ?? "", in: video, textOnly: textOnly) { return found }
        // A name in two languages ("夢 - Yume"): either will do when the singer is right as well.
        for part in names(inTwoLanguages: record.trackName ?? "") {
            if let found = identity(of: record, named: part, in: video, textOnly: textOnly), found.artistKnown { return found }
        }
        return nil
    }

    /// The two halves of a name that is given in Chinese, Japanese or Korean and in Latin letters, when it is.
    static func names(inTwoLanguages name: String) -> [String] {
        func isWide(_ text: String) -> Bool { text.unicodeScalars.contains { $0.value >= 0x1100 && CharacterSet.letters.contains($0) } }
        for separator in [" - ", " – ", " / ", "/", " | "] {
            let parts = name.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if parts.count == 2, isWide(parts[0]) != isWide(parts[1]) { return parts }
        }
        return []
    }

    private static func identity(of record: LRCLIBRecord, named trackName: String, in video: VideoText, textOnly: Bool) -> Identity? {
        guard textOnly ? record.hasPlainText : record.hasSynced, let length = record.duration else { return nil }
        // An instrumental video has no sung lyrics, however well the name and the length fit the song's.
        if SongVersion.isInstrumental(video.title), !SongVersion.isInstrumental(record) { return nil }
        let name = key(plainName(trackName))
        let artist = key(record.artistName ?? "")
        let titleKey = key(video.title)
        let channelKey = key(cleanChannel(video.channel))
        let han = ChineseScript.containsHan(trackName)
        // YouTube's own listing of the song in the video counts as much as the title does. A listed name that
        // only adds a note to the record's own ("Blinding Lights (Radio Edit)") is the same song.
        let listedName = video.music.contains { song in
            let listed = key(song.title)
            return listed == name || (listed.count > name.count && name.count >= (han ? 3 : 6) && listed.hasPrefix(name))
        }
        // A song's name in brackets of its own ("【楓Maple Leaf】") is known to be a name even at one character.
        let bracketed = bracketedNames(in: video.title).contains(name)
        guard name.count >= (han ? (bracketed ? 1 : 2) : 3), titleKey.contains(name) || listedName else { return nil }
        // An artist whose name is the track's name again ("=LOVE" by "=LOVE") is found wherever the
        // track's name is, so it says nothing about who sings.
        func says(_ singer: String) -> Bool {
            guard !singer.isEmpty, !(singer == name || name.contains(singer) || singer.contains(name)) else { return false }
            let listed = video.music.contains { song in
                let listedSinger = key(song.artist)
                return !listedSinger.isEmpty && (listedSinger.contains(singer) || singer.contains(listedSinger))
            }
            return titleKey.contains(singer) || listed || (!channelKey.isEmpty && (channelKey.contains(singer) || singer.contains(channelKey)))
        }
        // The names the record's artist goes by: the whole line, then each name in it without a bracketed alias.
        let artistKnown = !artist.isEmpty && artistKeys(of: record.artistName ?? "").contains(where: says)
        let tooShortToTrust = han ? name.count < 3 : name.count < 6
        if !artistKnown, tooShortToTrust { return nil }
        // A copy whose lines run well past its own stated length is not timed against that recording (its
        // length is wrong, or the lines come from another version), so nothing it says about timing holds.
        if let synced = record.syncedLyrics, let last = LRC.parse(synced).last?.time, last > length + 15 { return nil }
        return Identity(length: length, nameLength: name.count, artistKnown: artistKnown)
    }

    /// The names a record's artist line goes by, as keys: the whole line, then each name in it with a bracketed
    /// alias left off ("李常超（Lao乾妈）" is also "李常超"; "A & B" is "A" and "B"). Names too short to say anything
    /// are left out.
    static func artistKeys(of line: String) -> [String] {
        var keys = [key(line)]
        var base = line
        for open in ["(", "（", "[", "【"] {
            if let range = base.range(of: open) { base = String(base[..<range.lowerBound]) }
        }
        var parts = [base]
        for separator in [" / ", "/", "、", " & ", "&", ",", "，", ";", " feat. ", " feat ", " ft. ", " x ", " × "] {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        for part in parts {
            let name = key(part)
            if name.count >= (ChineseScript.containsHan(part) ? 2 : 4), !keys.contains(name) { keys.append(name) }
        }
        return keys
    }

    /// The song YouTube lists under a short video's description, when the video is that song: the reading of the
    /// title to look up instead of `parsed`. A title written to catch the eye ("Only the original singer can top the
    /// original! ...") is no song's name, but the music section names the recording in the video, with its singer.
    /// One or two listed songs only (a long list belongs to a compilation), in a video no longer than a song with
    /// a little around it, and something has to say the song is the video's: its name or its singer in the title or
    /// the channel, or the category Music. Nil when `parsed` already is the song, or when the listing is no more
    /// than background music of some other video.
    public static func listedSong(
        _ shelf: [ShelfSong],
        title: String,
        channel: String,
        category: String?,
        duration: TimeInterval,
        parsed: Guess
    ) -> Guess? {
        guard (1...2).contains(shelf.count), duration >= 30, duration <= 900 else { return nil }
        let titleKey = key(title)
        let channelKey = key(cleanChannel(channel))
        func named(_ song: ShelfSong) -> Bool {
            let name = key(song.title)
            return name.count >= (ChineseScript.containsHan(song.title) ? 2 : 3) && titleKey.contains(name)
        }
        let song: ShelfSong
        if let inTitle = shelf.first(where: named) {
            song = inTitle
        } else if shelf.count == 1 {
            song = shelf[0]
        } else {
            return nil
        }
        let name = key(song.title)
        guard !name.isEmpty, key(parsed.title) != name else { return nil }
        let sung = artistKeys(of: song.artist).dropFirst().first ?? key(song.artist)
        let singerSaid = !sung.isEmpty && (titleKey.contains(sung) || (!channelKey.isEmpty && (channelKey.contains(sung) || sung.contains(channelKey))))
        let isMusic = category?.caseInsensitiveCompare("Music") == .orderedSame
        guard named(song) || singerSaid || isMusic else { return nil }
        let artist = song.artist.isEmpty ? cleanChannel(channel) : song.artist
        return Guess(title: song.title, artist: artist)
    }

    /// The names a title sets apart in the brackets that hold a song's name (《后来》, 【楓Maple Leaf】), as keys: the
    /// whole of what stands inside, and its Chinese, Japanese or Korean half alone when a translation follows it.
    static func bracketedNames(in title: String) -> [String] {
        var names: [String] = []
        let clean = removeNoise(from: title)
        for (open, close) in titleBrackets {
            var rest = Substring(clean)
            while let start = rest.firstIndex(of: open), let end = rest[start...].firstIndex(of: close) {
                let inside = tidy(String(rest[rest.index(after: start)..<end]))
                rest = rest[rest.index(after: end)...]
                guard !inside.isEmpty, !isOnlyNoise(inside) else { continue }
                for name in [inside, TrackQuery.cjkWords(inside) ?? ""] {
                    let plain = key(name)
                    if !plain.isEmpty, !names.contains(plain) { names.append(plain) }
                }
            }
        }
        return names
    }

    /// Whether a record could be the song a live clip or a cover names in 《》, whoever sings it there: the title of a
    /// television clip often says who cried and not who wrote the song. The name alone does not settle which song of
    /// that name it is; `SharedWords` does that, by how many copies have the same words.
    static func isNamedPerformance(_ record: LRCLIBRecord, in video: VideoText, duration: TimeInterval) -> Bool {
        guard isPerformance(video.title), record.hasSynced, let length = record.duration, length >= 60, duration > 0,
              !SongVersion.isInstrumental(video.title) || SongVersion.isInstrumental(record),
              abs(length - duration) <= 0.65 * max(length, duration) else { return false }
        let name = key(plainName(record.trackName ?? ""))
        return name.count >= 2 && setApart(in: video.title).contains(name)
    }

    /// The names in 《》, 「」 or 『』 only: 【】 is used for notes as often as for names.
    private static func setApart(in title: String) -> [String] {
        let only = title.replacingOccurrences(of: "【", with: " ").replacingOccurrences(of: "】", with: " ")
        return bracketedNames(in: only)
    }

    /// Whether a record is the song in a video by its name and artist alone, whatever its length: its track name
    /// stands in the title and its artist in the title or the channel.
    public static func isSong(_ record: LRCLIBRecord, in video: VideoText) -> Bool {
        identity(of: record, in: video)?.artistKnown == true
    }

    /// How well a lyric record fits the video, lower being better, or nil when it is not the
    /// song in it. The record's own track name has to stand somewhere in the video's title, a
    /// short name also needs its artist in the title or the channel, and the lengths have to
    /// agree to within four seconds, because timed lyrics follow one particular recording.
    /// Only timed lyrics count: untimed text would be shown against the wrong moments.
    public static func score(_ record: LRCLIBRecord, for video: VideoText, duration: TimeInterval) -> Double? {
        guard duration > 0, let found = identity(of: record, in: video) else { return nil }
        let difference = abs(found.length - duration)
        // A live performance or a cover is not the studio recording, and a television clip is
        // often cut short, so its length can be far from the record's. The studio words are
        // still the right words; their timing is then lined up with the video's captions.
        let allowance = isPerformance(video.title) && found.artistKnown ? 0.65 * max(found.length, duration) : 4
        guard difference <= allowance else { return nil }
        // A longer name that fits is more likely to be the song than a word inside it.
        return difference - Double(min(found.nameLength, 24)) * 0.15 - (found.artistKnown ? 1.5 : 0)
    }

    /// How well a record fits as the song in a video whose length is nowhere near any copy's, lower
    /// being better, or nil. Used only when `score` accepted nothing. A music video runs longer than the
    /// recording (an intro, a skit, a longer end) or is a cut of it, so a record from the same artist that is
    /// several seconds longer or shorter can be it. A live clip or a cover is the same words at any length, so only a
    /// long and distinctive name is enough there. What it gets is the studio recording's words and timing,
    /// not timing for this video, which the caller must say.
    public static func studioFit(_ record: LRCLIBRecord, for video: VideoText, duration: TimeInterval) -> Double? {
        guard duration > 0, let found = identity(of: record, in: video), found.length >= 60 else { return nil }
        let difference = duration - found.length
        if isPerformance(video.title) {
            guard abs(difference) <= 0.65 * max(found.length, duration) else { return nil }
            let han = ChineseScript.containsHan(record.trackName ?? "")
            guard found.artistKnown || found.nameLength >= (han ? 4 : 10) else { return nil }
        } else {
            // Longer: an intro, a skit, a longer end. Shorter: a cut version of the video. Either way the words
            // are the song's; only the clock is in doubt.
            let longer = difference > 4 && difference <= min(120, 0.5 * found.length)
            let shorter = difference < -4 && -difference <= 0.4 * found.length
            guard found.artistKnown, longer || shorter else { return nil }
        }
        return abs(difference) - Double(min(found.nameLength, 24)) * 0.15 - (found.artistKnown ? 1.5 : 0)
    }

    /// Whether lyrics without times are those of the song in a video, going by its name, its singer and about its length.
    static func isText(_ record: LRCLIBRecord, of video: VideoText, duration: TimeInterval) -> Bool {
        guard duration > 0, let found = identity(of: record, in: video, textOnly: true), found.artistKnown, found.length >= 60 else { return false }
        let difference = duration - found.length
        return isPerformance(video.title) ? abs(difference) <= 0.65 * max(found.length, duration) : difference <= min(120, 0.5 * found.length) && -difference <= 0.4 * found.length
    }

    /// True when the title says the video is a live performance, a cover or a television
    /// clip of a song, not the song's own recording.
    public static func isPerformance(_ title: String) -> Bool {
        let lower = title.lowercased()
        let cjk = ["翻唱", "現場", "现场", "纯享", "純享", "演唱會", "演唱会", "舞台", "彈唱", "弹唱", "清唱", "改編", "改编", "合唱版", "煙嗓", "烟嗓"]
        if cjk.contains(where: { lower.contains($0) }) { return true }
        let words = ["live", "cover", "performance", "acoustic", "unplugged", "concert", "session", "tv show"]
        let letters = lower.split(whereSeparator: { !$0.isLetter }).map(String.init)
        return words.contains { word in word.contains(" ") ? lower.contains(word) : letters.contains(word) }
    }

    /// The same text whether it is written in Traditional or Simplified Chinese: lower case,
    /// letters and numbers only. Brackets are kept, because a song's name often stands in them.
    static func key(_ text: String) -> String {
        let simplified = ChineseScript.plainLatin(ChineseScript.convert(text, .toSimplified).lowercased())
        return String(simplified.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// The pieces a title is made of, cut at dashes, bars and slashes, with the notes about the
    /// upload ("(Official Video)", 【纯享】) taken out.
    private static func pieces(of rawTitle: String) -> [String] {
        var text = tidy(removeLeadingLabel(from: tidy(removeTrailingLabels(from: removeNoise(from: rawTitle)))))
        for separator in [" - ", " – ", " — ", " ‐ ", " | ", "｜", " ~ ", " / ", "／"] {
            text = text.replacingOccurrences(of: separator, with: "\u{1F}")
        }
        return text.split(separator: "\u{1F}").map { unwrap(tidy(String($0))) }.filter { !$0.isEmpty }
    }

    /// The uploader's name without "- Topic", "VEVO" or "Official".
    public static func cleanChannel(_ channel: String) -> String {
        var name = tidy(channel)
        for suffix in [" - Topic", "- Topic", "VEVO", "Vevo", " Official YouTube Channel", " Official Channel", " Official", "官方頻道", "官方频道", " 官方"] {
            if name.hasSuffix(suffix), name.count > suffix.count {
                name = String(name.dropLast(suffix.count))
            }
        }
        return tidy(name)
    }

    // MARK: Cleaning

    private static let noisePattern = try! NSRegularExpression(
        pattern: #"\b(official|music\s+video|lyrics?|lyric\s+video|audio|video|mv|m/v|hd|hq|4k|8k|1080p|720p|visuali[sz]er|live|performance|remaster(ed)?|full\s+version|clip|explicit|prod\.?|side\s+[ab]|teaser|oficial|officiel|offiziell|ufficiale|vietsub|engsub|eng\s+sub|color\s+coded|letra|paroles|sub\s+espa[nñ]ol)\b"#,
        options: [.caseInsensitive]
    )
    private static let noiseCJK = ["官方", "歌詞", "歌词", "完整版", "高音質", "高音质", "字幕", "中字", "動態歌詞", "动态歌词", "歌詞付き", "公式", "現場", "现场", "無損", "无损", "純享", "纯享", "MV", "主題曲", "主题曲", "插曲", "片尾曲", "片頭曲", "片头曲", "原聲帶", "原声带"]
    private static let trailingLabel = try! NSRegularExpression(
        pattern: #"[\s\-–—|｜:~]*(?<![\p{L}\p{N}])(official\s+)?(music\s+)?(video|mv|m/v|audio|lyric\s+video|lyrics?|visuali[sz]er)\s*$"#,
        options: [.caseInsensitive]
    )
    private static let trailingLabelCJK = try! NSRegularExpression(
        pattern: #"[\s\-–—|｜:~]*(官方|完整版|歌詞版|歌词版|歌詞|歌词|高音質|高音质|動態歌詞|动态歌词)?\s*(MV|mv|版)?\s*$"#
    )
    /// Brackets that only ever wrap a note about the upload.
    private static let noteBrackets: [(open: Character, close: Character)] = [("(", ")"), ("[", "]"), ("（", "）"), ("【", "】"), ("{", "}")]
    /// Brackets that wrap the song's name in Chinese and Japanese titles.
    private static let titleBrackets: [(open: Character, close: Character)] = [("【", "】"), ("《", "》"), ("「", "」"), ("『", "』")]

    private static func isNoise(_ inside: String) -> Bool {
        let range = NSRange(inside.startIndex..., in: inside)
        if noisePattern.firstMatch(in: inside, options: [], range: range) != nil { return true }
        return noiseCJK.contains { inside.localizedCaseInsensitiveContains($0) }
    }

    /// Removes every bracketed note that is about the upload ("(Official Video)", "[4K]",
    /// "【歌詞】") and keeps the ones that are about the song ("(feat. X)", "(Remix)", the
    /// 【song】 in a Chinese title).
    private static func removeNoise(from text: String) -> String {
        var result = withoutHashtags(text)
        while let group = firstNoiseGroup(in: result) {
            result.removeSubrange(group)
        }
        return result
    }

    private static let trailingTags = try! NSRegularExpression(pattern: #"(\s+#[\p{L}\p{N}_]+)+\s*$"#)
    private static let tagSign = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])[#＃](?=\p{L})"#)

    /// "#汪苏泷 #单依纯《#如果爱忘了》" names the singers and the song, only as hashtags: the signs go, the words stay.
    /// Tags after a title that already names a song ("Artist - Song #live #music") go altogether.
    static func withoutHashtags(_ text: String) -> String {
        guard text.contains("#") || text.contains("＃") else { return text }
        var result = text
        if let match = trailingTags.firstMatch(in: result, range: NSRange(result.startIndex..., in: result)), let range = Range(match.range, in: result) {
            let before = String(result[..<range.lowerBound])
            let names = [" - ", " – ", " — ", " | ", "｜", "》", "」", "』", "】"].contains { before.contains($0) }
            let isOpen = before.last.map { "-–—|｜:".contains($0) } ?? true
            if names, !isOpen { result = before }
        }
        return tagSign.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "")
    }

    /// What a record's name says about where the song was used: 想你时风起 (电视剧《…》回忆主题曲). No video repeats that.
    private static let tieIns = ["主題曲", "主题曲", "插曲", "片尾曲", "片頭曲", "片头曲", "推廣曲", "推广曲", "宣傳曲", "宣传曲", "印象曲", "原聲帶", "原声带", "電視劇", "电视剧", "網劇", "网剧", "電影", "电影", "發行版", "发行版"]

    /// A record's name without that.
    static func plainName(_ name: String) -> String {
        for open in [" (", "(", "（", " - ", " – "] {
            guard let range = name.range(of: open), range.lowerBound > name.startIndex else { continue }
            let note = name[range.upperBound...]
            if tieIns.contains(where: { note.contains($0) }) { return tidy(String(name[..<range.lowerBound])) }
        }
        return name
    }

    /// Brackets that usually hold a song's name, so one is only a note about the upload when it holds nothing else.
    private static let strictBrackets: [(open: Character, close: Character)] = [("《", "》"), ("「", "」"), ("『", "』")]

    /// True when the text is nothing but notes about the upload ("歌词版", "Official Video").
    private static func isOnlyNoise(_ text: String) -> Bool {
        var rest = noisePattern.stringByReplacingMatches(in: text, options: [], range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        for word in noiseCJK + ["版本", "版"] { rest = rest.replacingOccurrences(of: word, with: " ", options: .caseInsensitive) }
        return !rest.contains { $0.isLetter || $0.isNumber }
    }

    private static func firstNoiseGroup(in text: String) -> ClosedRange<String.Index>? {
        var all: [(open: Character, close: Character, strict: Bool)] = noteBrackets.map { (open: $0.open, close: $0.close, strict: false) }
        all += strictBrackets.map { (open: $0.open, close: $0.close, strict: true) }
        for (open, close, strict) in all {
            var searchFrom = text.startIndex
            while searchFrom < text.endIndex, let start = text[searchFrom...].firstIndex(of: open) {
                var depth = 0
                var end: String.Index?
                var i = start
                while i < text.endIndex {
                    if text[i] == open { depth += 1 } else if text[i] == close {
                        depth -= 1
                        if depth == 0 { end = i; break }
                    }
                    i = text.index(after: i)
                }
                guard let end else { break }
                let inside = String(text[text.index(after: start)..<end])
                if strict ? isOnlyNoise(inside) : isNoise(inside) { return start...end }
                searchFrom = text.index(after: start)
            }
        }
        return nil
    }

    private static func removeTrailingLabels(from text: String) -> String {
        var result = text
        for _ in 0..<3 {
            let before = result
            let range = NSRange(result.startIndex..., in: result)
            if let match = trailingLabel.firstMatch(in: result, options: [], range: range),
               let swift = Range(match.range, in: result), match.range.length > 0 {
                result.removeSubrange(swift)
            }
            let again = NSRange(result.startIndex..., in: result)
            if let match = trailingLabelCJK.firstMatch(in: result, options: [], range: again),
               let swift = Range(match.range, in: result), match.range.length > 0 {
                result.removeSubrange(swift)
            }
            if result == before { break }
        }
        return result
    }

    /// The part of a title before the first bar, where the rest names a programme or a channel.
    private static func barHead(_ text: String) -> String {
        var head = text
        for bar in [" | ", "｜"] {
            if let range = head.range(of: bar) { head = String(head[..<range.lowerBound]) }
        }
        return head
    }

    /// Takes off notes such as 【纯享】 at the very start.
    private static func dropLeadingNotes(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespaces)
        while let first = result.first,
              let pair = noteBrackets.first(where: { $0.open == first }),
              let close = result.firstIndex(of: pair.close) {
            result = String(result[result.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    /// "【纯享】薛之谦《租购》眼神传递故事 | 音乐缘计划 | iQIYI" gives 薛之谦 and 租购: the song is in
    /// 《》, 「」 or 『』 and the artist stands right before it. Without an artist before it, the
    /// bracket is a work or a phrase and is left alone.
    private static func bracketedSong(in text: String) -> (artist: String, title: String)? {
        let head = barHead(text)
        let pairs: [(open: Character, close: Character)] = [("《", "》"), ("「", "」"), ("『", "』")]
        for (open, close) in pairs {
            guard let start = head.firstIndex(of: open),
                  let end = head[head.index(after: start)...].firstIndex(of: close) else { continue }
            let inside = tidy(String(head[head.index(after: start)..<end]))
            let before = tidy(dropLeadingNotes(String(head[..<start])))
            guard !inside.isEmpty, !before.isEmpty, before.count <= 24 else { continue }
            // A bracket inside other brackets ("(電影《Film》主題曲)") is part of a note, not the song.
            guard isBalanced(before), !isOnlyNoise(inside) else { continue }
            return (before, inside)
        }
        return nil
    }

    /// "周杰倫 Jay Chou【七里香】" gives the artist before the bracket and the song inside it.
    private static func splitAtContainer(_ text: String) -> (artist: String, title: String)? {
        for (open, close) in titleBrackets {
            guard let start = text.firstIndex(of: open),
                  let end = text[text.index(after: start)...].firstIndex(of: close) else { continue }
            let inside = tidy(String(text[text.index(after: start)..<end]))
            let before = tidy(String(text[..<start]))
            let after = tidy(String(text[text.index(after: end)...]))
            guard !inside.isEmpty, isBalanced(before), !isOnlyNoise(inside) else { continue }
            // Only when the bracket closes the title: "Artist【Song】". A bracket in the
            // middle of other words is a phrase, not a song name.
            if after.isEmpty { return (before, inside) }
            // "《Song》Artist": the artist follows the brackets.
            if before.isEmpty, after.count <= 30 { return (after, inside) }
        }
        return nil
    }

    /// A note at the very start of a title that says what kind of upload it is: "Lyrics | Artist - Song".
    private static let leadingLabel = try! NSRegularExpression(
        pattern: #"^\s*(official\s+)?(music\s+video|lyric\s+video|lyrics?|audio|video|mv|m/v|karaoke|visuali[sz]er)\s*[|:\-–—｜~]\s*(?=\S)"#,
        options: [.caseInsensitive]
    )

    private static func removeLeadingLabel(from text: String) -> String {
        guard let match = leadingLabel.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text), match.range.length > 0 else { return text }
        return String(text[range.upperBound...])
    }

    /// "aespa 에스파 'Supernova'" gives the artist before the quotes and the song inside them. The
    /// opening quote must start a word and the closing one end the title, so apostrophes in
    /// words ("Don't Stop") are left alone.
    private static func quotedSong(in text: String) -> (artist: String, title: String)? {
        let pairs: [(open: Character, close: Character)] = [("'", "'"), ("\"", "\""), ("“", "”"), ("‘", "’")]
        for (open, close) in pairs {
            guard text.last == close, let start = text.firstIndex(of: open), start != text.index(before: text.endIndex) else { continue }
            if start != text.startIndex, text[text.index(before: start)] != " " { continue }
            let inside = tidy(String(text[text.index(after: start)..<text.index(before: text.endIndex)]))
            let before = tidy(String(text[..<start]))
            guard !inside.isEmpty, !before.isEmpty, before.count <= 40, !inside.contains(String(open)) else { continue }
            // "Artist - Song 'Remix'" is not an artist and a song in quotes.
            if [" - ", " – ", " — ", " | ", "｜"].contains(where: { before.contains($0) }) { continue }
            return (before, inside)
        }
        return nil
    }

    /// True when every bracket opened in the text is closed in it.
    private static func isBalanced(_ text: String) -> Bool {
        for (open, close) in noteBrackets {
            if text.filter({ $0 == open }).count != text.filter({ $0 == close }).count { return false }
        }
        return true
    }

    /// "Song" for 《Song》 or "Song" in quotes.
    private static func unwrap(_ text: String) -> String {
        var result = text
        for (open, close) in titleBrackets {
            if result.first == open, result.last == close, result.count > 2 {
                result = String(result.dropFirst().dropLast())
            }
        }
        let quotes = CharacterSet(charactersIn: "\"“”‘’'")
        return result.trimmingCharacters(in: quotes.union(.whitespaces))
    }

    private static func matches(_ a: String, _ b: String) -> Bool {
        let x = a.lowercased().filter { $0.isLetter || $0.isNumber }
        let y = b.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !x.isEmpty, !y.isEmpty else { return false }
        return x == y || x.contains(y) || y.contains(x)
    }

    /// Collapses runs of spaces and trims spaces and the dashes left at the ends.
    private static func tidy(_ text: String) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\u{3000}", with: " ")
            .split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
            .joined(separator: " ")
        return collapsed.trimmingCharacters(in: CharacterSet(charactersIn: " -–—|｜:~"))
    }
}
