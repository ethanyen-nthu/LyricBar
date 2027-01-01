// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// What a YouTube video's own page says about the songs in it. YouTube Music plays hour-long mixes too, but its page
/// does not carry their description, so the public page of the same video is read, once.
public struct WatchPage: Equatable, Sendable {
    public var description = ""
    /// YouTube's chapters, as lines of "3:07 Name", when the video has them.
    public var chapters = ""

    /// The one of the two that lists more songs with times.
    public var list: String {
        func times(_ text: String) -> Int { TrackList.candidates(in: text).count }
        return times(chapters) > times(description) ? chapters : description
    }

    public static func request(id: String) -> URLRequest? {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
              let url = URL(string: "https://www.youtube.com/watch?v=" + id) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpShouldHandleCookies = false
        return request
    }

    public static func fetch(id: String) async -> WatchPage? {
        guard let request = request(id: id), let answer = try? await URLSession.shared.data(for: request),
              (answer.1 as? HTTPURLResponse)?.statusCode == 200, let html = String(data: answer.0, encoding: .utf8) else { return nil }
        return read(html, id: id)
    }

    public static func read(_ html: String, id: String) -> WatchPage? {
        var page = WatchPage()
        // The details of the video itself, and not those of one suggested next to it.
        if let details = html.range(of: "\"videoDetails\":{\"videoId\":\"" + id + "\""),
           let key = html.range(of: "\"shortDescription\":", range: details.upperBound..<html.endIndex) {
            page.description = string(in: html, from: key.upperBound) ?? ""
        }
        if let data = object(after: "ytInitialData = ", in: html), let root = try? JSONSerialization.jsonObject(with: Data(data.utf8)) {
            page.chapters = chapterLines(in: root)
            if page.description.isEmpty { page.description = text(under: ["attributedDescriptionBodyText", "attributedDescription"], in: root) }
        }
        return page.description.isEmpty && page.chapters.isEmpty ? nil : page
    }

    /// The JSON string that starts at `from`.
    private static func string(in html: String, from: String.Index) -> String? {
        guard from < html.endIndex, html[from] == "\"" else { return nil }
        var at = html.utf8.index(after: from), escaped = false
        while at < html.utf8.endIndex {
            let byte = html.utf8[at]
            if escaped { escaped = false } else if byte == 0x5C { escaped = true } else if byte == 0x22 { break }
            at = html.utf8.index(after: at)
        }
        guard at < html.utf8.endIndex else { return nil }
        return try? JSONDecoder().decode([String].self, from: Data(("[" + html[from...at] + "]").utf8)).first
    }

    private static func object(after mark: String, in html: String) -> String? {
        guard let start = html.range(of: mark), let end = html.range(of: ";</script>", range: start.upperBound..<html.endIndex) else { return nil }
        return String(html[start.upperBound..<end.lowerBound])
    }

    /// The longest text under one of these names.
    private static func text(under names: Set<String>, in root: Any) -> String {
        var best = ""
        func look(_ node: Any, _ depth: Int) {
            guard depth < 40 else { return }
            if let map = node as? [String: Any] {
                for (name, value) in map {
                    if names.contains(name), let content = (value as? [String: Any])?["content"] as? String, content.count > best.count { best = content }
                    if value is [String: Any] || value is [Any] { look(value, depth + 1) }
                }
            } else if let list = node as? [Any] {
                for value in list { look(value, depth + 1) }
            }
        }
        look(root, 0)
        return best
    }

    private static func chapterLines(in root: Any) -> String {
        var found: [(Int, String)] = []
        func look(_ node: Any, _ depth: Int) {
            guard depth < 40 else { return }
            if let map = node as? [String: Any] {
                if let marks = map["markersMap"] as? [[String: Any]] {
                    for mark in marks where (mark["key"] as? String)?.contains("CHAPTERS") == true {
                        let list = ((mark["value"] as? [String: Any])?["chapters"] as? [[String: Any]] ?? []).compactMap { item -> (Int, String)? in
                            guard let chapter = item["chapterRenderer"] as? [String: Any] else { return nil }
                            let start = (chapter["timeRangeStartMillis"] as? NSNumber)?.intValue ?? 0
                            let title = chapter["title"] as? [String: Any]
                            let name = title?["simpleText"] as? String ?? (title?["runs"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
                            return name.isEmpty ? nil : (start / 1000, name)
                        }
                        if list.count > found.count { found = list }
                    }
                }
                for value in map.values where value is [String: Any] || value is [Any] { look(value, depth + 1) }
            } else if let list = node as? [Any] {
                for value in list { look(value, depth + 1) }
            }
        }
        look(root, 0)
        return found.map { String(format: "%d:%02d %@", $0.0 / 60, $0.0 % 60, $0.1) }.joined(separator: "\n")
    }
}
