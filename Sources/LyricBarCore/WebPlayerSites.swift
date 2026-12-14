// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The music sites LyricBar follows in a browser tab, besides YouTube. A tab is only read when
/// its address holds one of these names (or one the person added), so nothing else open in the
/// browser is looked at.
public enum WebPlayerSites {
    public struct Site: Equatable, Sendable {
        public let name: String
        /// Pieces of the address that mean this site, such as "music.amazon." (it has one address
        /// per country).
        public let hosts: [String]
    }

    public static let known: [Site] = [
        Site(name: "Amazon Music", hosts: ["music.amazon."]),
        Site(name: "TIDAL", hosts: ["tidal.com"]),
        Site(name: "Deezer", hosts: ["deezer.com"]),
        Site(name: "SoundCloud", hosts: ["soundcloud.com"]),
        Site(name: "Apple Music", hosts: ["music.apple.com"]),
        Site(name: "Spotify", hosts: ["open.spotify.com"]),
        Site(name: "Pandora", hosts: ["pandora.com"]),
        Site(name: "Bandcamp", hosts: ["bandcamp.com"]),
        Site(name: "Qobuz", hosts: ["qobuz.com"]),
        Site(name: "KKBOX", hosts: ["kkbox.com"]),
        Site(name: "LINE MUSIC", hosts: ["music.line.me"]),
        Site(name: "NetEase Cloud Music", hosts: ["music.163.com"]),
        Site(name: "QQ Music", hosts: ["y.qq.com"]),
        Site(name: "Napster", hosts: ["napster.com"]),
        Site(name: "Anghami", hosts: ["anghami.com"]),
        Site(name: "JioSaavn", hosts: ["jiosaavn.com"]),
        Site(name: "Audiomack", hosts: ["audiomack.com"]),
        Site(name: "Yandex Music", hosts: ["music.yandex."]),
    ]

    /// Host names typed by the person, one or more separated by commas, spaces or new lines.
    /// Only letters, digits, dots and dashes are kept, so nothing typed can end up as script.
    public static func extraHosts(from text: String) -> [String] {
        var out: [String] = []
        for piece in text.split(whereSeparator: { ",; \n\t".contains($0) }) {
            var host = piece.lowercased()
            for prefix in ["https://", "http://"] where host.hasPrefix(prefix) { host = String(host.dropFirst(prefix.count)) }
            if let slash = host.firstIndex(of: "/") { host = String(host[..<slash]) }
            host = String(host.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
            if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
            if host.count >= 5, host.contains("."), !out.contains(host) { out.append(host) }
            if out.count == 12 { break }
        }
        return out
    }

    /// Every piece of an address that makes a tab worth reading: the known sites and the extras.
    public static func addressPieces(extra: [String]) -> [String] {
        known.flatMap(\.hosts) + extra
    }

    /// The site a page is on (by its host name), for the status line.
    public static func name(forHost host: String, extra: [String] = []) -> String {
        let lower = host.lowercased()
        if let site = known.first(where: { $0.hosts.contains { lower.contains($0) } }) { return site.name }
        if let own = extra.first(where: { lower.contains($0) }) { return own }
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }
}
