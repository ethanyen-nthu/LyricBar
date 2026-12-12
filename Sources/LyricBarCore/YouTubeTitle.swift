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
        let song = tidy(removeNoise(from: title))
        guard !song.isEmpty else { return nil }
        let artist = byline
            .components(separatedBy: "•")
            .first
            .map(tidy) ?? ""
        return Guess(title: song, artist: artist)
    }

    /// The song and artist for an ordinary YouTube video.
    public static func parse(title rawTitle: String, channel: String) -> Guess {
        let channelName = cleanChannel(channel)
        var text = removeNoise(from: rawTitle)
        text = removeTrailingLabels(from: text)
        text = tidy(text)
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
        return Guess(title: unwrap(text), artist: channelName)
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
        pattern: #"\b(official|music\s+video|lyrics?|lyric\s+video|audio|video|mv|m/v|hd|hq|4k|8k|1080p|720p|visuali[sz]er|live|performance|remaster(ed)?|full\s+version|clip|explicit|prod\.?)\b"#,
        options: [.caseInsensitive]
    )
    private static let noiseCJK = ["官方", "歌詞", "歌词", "完整版", "高音質", "高音质", "字幕", "中字", "動態歌詞", "动态歌词", "歌詞付き", "公式", "現場", "现场", "無損", "无损", "純享", "纯享", "MV"]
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
        var result = text
        while let group = firstNoiseGroup(in: result) {
            result.removeSubrange(group)
        }
        return result
    }

    private static func firstNoiseGroup(in text: String) -> ClosedRange<String.Index>? {
        for (open, close) in noteBrackets {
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
                if isNoise(String(text[text.index(after: start)..<end])) { return start...end }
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
            guard !inside.isEmpty else { continue }
            // Only when the bracket closes the title: "Artist【Song】". A bracket in the
            // middle of other words is a phrase, not a song name.
            if after.isEmpty { return (before, inside) }
        }
        return nil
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
