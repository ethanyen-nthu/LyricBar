// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// TTML, the timed-text format Apple Music's word-by-word lyrics come in: every line is a `<p>`
/// with a start time, and every word (or syllable) inside it is a `<span>` with its own. This reads
/// it into the enhanced LRC text the rest of LyricBar already understands. It is a small scanner
/// for this one shape, not a general XML reader, so a file that does not look right gives nil.
public enum TTML {
    public struct Result: Equatable, Sendable {
        public var lrc: String
        /// The length of the song, when the file says.
        public var duration: TimeInterval?
    }

    private static let token = try! NSRegularExpression(pattern: "<[^>]+>|[^<]+")
    private static let attribute = try! NSRegularExpression(pattern: "([A-Za-z:]+)=\"([^\"]*)\"")

    /// "27.395", "1:03.250" and "1:02:03.5" are all times; so is any of them followed by "s".
    public static func seconds(_ text: String) -> TimeInterval? {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.hasSuffix("s") { t.removeLast() }
        guard !t.isEmpty else { return nil }
        var total = 0.0
        for part in t.split(separator: ":", omittingEmptySubsequences: false) {
            guard let value = Double(part), value >= 0 else { return nil }
            total = total * 60 + value
        }
        return total
    }

    private static func stamp(_ seconds: TimeInterval) -> String {
        let cs = max(0, Int((seconds * 100 + 1e-6).rounded(.down)))
        return String(format: "%02d:%02d.%02d", cs / 6000, (cs % 6000) / 100, cs % 100)
    }

    static func unescape(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = text
        for (entity, value) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&#x27;", "'"), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: entity, with: value)
        }
        return out
    }

    private static func attributes(of tag: String) -> [String: String] {
        let ns = tag as NSString
        var found: [String: String] = [:]
        for match in attribute.matches(in: tag, range: NSRange(location: 0, length: ns.length)) {
            found[ns.substring(with: match.range(at: 1))] = ns.substring(with: match.range(at: 2))
        }
        return found
    }

    private struct Span {
        var begin: TimeInterval?
        var hasChild = false
        var text = ""
    }

    /// Enhanced LRC (`[mm:ss.xx]<mm:ss.xx>word<mm:ss.xx>word`) from TTML. Nil when fewer than three
    /// lines have words.
    public static func enhancedLRC(from ttml: String) -> Result? {
        let ns = ttml as NSString
        var duration: TimeInterval?
        var inLine = false
        var lineStart: TimeInterval = 0
        var pieces: [(time: TimeInterval?, text: String)] = []
        var spans: [Span] = []
        var lrcLines: [String] = []

        func finishLine() {
            // Trim the line's own edges, then write it.
            while let first = pieces.first, first.text.allSatisfy({ $0 == " " || $0 == "\n" }), first.time == nil { pieces.removeFirst() }
            while let last = pieces.last, last.text.allSatisfy({ $0 == " " || $0 == "\n" }), last.time == nil { pieces.removeLast() }
            guard !pieces.isEmpty else { return }
            if let i = pieces.indices.first { pieces[i].text = String(pieces[i].text.drop(while: { $0 == " " || $0 == "\n" })) }
            if let i = pieces.indices.last {
                while pieces[i].text.last == " " || pieces[i].text.last == "\n" { pieces[i].text.removeLast() }
            }
            let plain = pieces.map(\.text).joined()
            guard !plain.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            var lrc = "[\(stamp(lineStart))]"
            for piece in pieces {
                if let time = piece.time, !piece.text.isEmpty { lrc += "<\(stamp(time))>" }
                lrc += piece.text
            }
            lrcLines.append(lrc)
        }

        for match in token.matches(in: ttml, range: NSRange(location: 0, length: ns.length)) {
            let piece = ns.substring(with: match.range)
            if piece.hasPrefix("<") {
                if piece.hasPrefix("<?") || piece.hasPrefix("<!") { continue }
                let closing = piece.hasPrefix("</")
                let selfClosing = piece.hasSuffix("/>")
                let name = piece.dropFirst(closing ? 2 : 1).prefix(while: { $0 != " " && $0 != ">" && $0 != "/" && $0 != "\n" })
                switch (name, closing) {
                case ("body", false):
                    if let dur = attributes(of: piece)["dur"] { duration = seconds(dur) }
                case ("p", false):
                    if selfClosing { continue }
                    inLine = true
                    pieces = []
                    spans = []
                    lineStart = attributes(of: piece)["begin"].flatMap(seconds) ?? 0
                case ("p", true):
                    if inLine { finishLine() }
                    inLine = false
                case ("span", false):
                    guard inLine, !selfClosing else { continue }
                    if !spans.isEmpty { spans[spans.count - 1].hasChild = true }
                    spans.append(Span(begin: attributes(of: piece)["begin"].flatMap(seconds)))
                case ("span", true):
                    guard inLine, let span = spans.popLast() else { continue }
                    if !span.hasChild, !span.text.isEmpty { pieces.append((span.begin, span.text)) }
                default:
                    break
                }
            } else if inLine {
                let text = unescape(piece)
                if spans.isEmpty {
                    // Between words: the space that separates them.
                    pieces.append((nil, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? " " : text))
                } else {
                    spans[spans.count - 1].text += text
                }
            }
        }
        guard lrcLines.count >= 3 else { return nil }
        return Result(lrc: lrcLines.joined(separator: "\n"), duration: duration)
    }
}

/// Better Lyrics' public lyrics service (api.betterlyrics.org), which holds Apple Music's word by
/// word lyrics for many songs. It is free and asks for no key; songs nobody has asked it about yet
/// are refused, so this is a bonus on top of the other sources, never the only one. Every answer
/// is checked, and any surprise means "nothing found".
public struct BetterLyricsSource: FallbackLyricsSource {
    public typealias Fetch = @Sendable (URLRequest) async throws -> Data

    public let name = "Better Lyrics"
    public var givesWordTiming: Bool { true }
    private let fetch: Fetch

    /// Better Lyrics records are numbered from here downwards, far from Kugou's and NetEase's.
    public static let baseID = -4_000_000_000_000

    public init(fetch: @escaping Fetch = BetterLyricsSource.liveFetch) {
        self.fetch = fetch
    }

    public static let liveFetch: Fetch = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count < 3_000_000 else {
            throw LyricsError.invalidResponse
        }
        return data
    }

    public func find(_ query: TrackQuery) async -> LRCLIBRecord? {
        guard query.duration > 0, !query.title.isEmpty else { return nil }
        // It answers for the songs it already knows, each under the very words it was asked with, and almost always
        // without the album. So the plain name goes first, then the full one, and the album last.
        var tries: [TrackQuery] = []
        func add(_ q: TrackQuery, album: String = "") {
            var one = q
            one.album = album
            if !tries.contains(one) { tries.append(one) }
        }
        add(query.cleaned())
        add(query)
        if let head = query.cjkHead() { add(head.cleaned()) }
        if !query.album.isEmpty { add(query.cleaned(), album: query.album) }
        for attempt in tries {
            guard let data = try? await fetch(Self.request(for: attempt)),
                  let record = Self.record(from: data, for: attempt, original: query)
            else { continue }
            return record
        }
        return nil
    }

    static func request(for query: TrackQuery) -> URLRequest {
        var parts = URLComponents(string: "https://api.betterlyrics.org/getLyrics")!
        var items = [
            URLQueryItem(name: "s", value: query.title),
            URLQueryItem(name: "a", value: query.artist),
        ]
        if !query.album.isEmpty { items.append(URLQueryItem(name: "al", value: query.album)) }
        items.append(URLQueryItem(name: "d", value: String(Int(query.duration.rounded()))))
        parts.queryItems = items
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: parts.url!)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("LyricBar/1.0 (https://github.com/ethanyen-nthu/LyricBar)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private struct Answer: Decodable { let ttml: String? }

    static func record(from data: Data, for query: TrackQuery, original: TrackQuery) -> LRCLIBRecord? {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data),
              let ttml = answer.ttml, let parsed = TTML.enhancedLRC(from: ttml)
        else { return nil }
        // A copy of a very different length is another recording (a live cut, a medley).
        if let length = parsed.duration, length > 0, original.duration > 0 {
            let ratio = length / original.duration
            guard ratio > 0.85, ratio < 1.15 else { return nil }
        }
        return LRCLIBRecord(
            id: baseID - Self.number(for: query),
            trackName: query.title,
            artistName: query.artist,
            albumName: query.album.isEmpty ? nil : query.album,
            duration: parsed.duration,
            instrumental: false,
            plainLyrics: nil,
            syncedLyrics: parsed.lrc
        )
    }

    /// The same song always gets the same number.
    static func number(for query: TrackQuery) -> Int {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in (query.title.lowercased() + "\u{1}" + query.artist.lowercased()).utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return Int(hash % 900_000_000)
    }
}
