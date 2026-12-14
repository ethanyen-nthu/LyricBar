// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import CryptoKit
import Foundation

/// A version like `1.4.2`. Compares numerically, so `0.10.0` is newer than `0.9.0`.
public struct AppVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let parts: [Int]

    /// Accepts `1.2.3`, `v1.2.3` and `1.2.3-beta`. Anything else (such as `dev`) gives nil.
    public init?(_ string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        if let cut = text.firstIndex(where: { $0 == "-" || $0 == "+" }) { text = String(text[..<cut]) }
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !pieces.isEmpty, !pieces.contains(where: { $0 == nil }) else { return nil }
        parts = pieces.compactMap { $0 }
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    private static func padded(_ a: [Int], _ b: [Int]) -> ([Int], [Int]) {
        let n = max(a.count, b.count)
        return (a + Array(repeating: 0, count: n - a.count), b + Array(repeating: 0, count: n - b.count))
    }

    public static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let (a, b) = padded(lhs.parts, rhs.parts)
        return a == b
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let (a, b) = padded(lhs.parts, rhs.parts)
        return a.lexicographicallyPrecedes(b)
    }
}

/// The parts of GitHub's "latest release" response that the updater needs.
public struct GitHubRelease: Decodable, Sendable {
    public struct Asset: Decodable, Sendable {
        public let name: String
        public let size: Int
        public let downloadURL: URL
        /// GitHub's own fingerprint of the file, such as `sha256:ab12…`. Newer uploads have one.
        public let digest: String?

        enum CodingKeys: String, CodingKey {
            case name, size, digest
            case downloadURL = "browser_download_url"
        }

        public init(name: String, size: Int, downloadURL: URL, digest: String? = nil) {
            self.name = name
            self.size = size
            self.downloadURL = downloadURL
            self.digest = digest
        }
    }

    public let tagName: String
    public let name: String?
    public let body: String?
    public let draft: Bool?
    public let prerelease: Bool?
    public let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case name, body, draft, prerelease, assets
        case tagName = "tag_name"
    }

    public var version: AppVersion? { AppVersion(tagName) }

    /// The app, zipped. The `.dmg` is for people installing by hand.
    public var zipAsset: Asset? {
        assets.first { $0.name.hasPrefix("LyricBar") && $0.name.hasSuffix(".zip") }
    }

    /// The small text file with the zip's SHA-256, which each release carries beside it.
    public var checksumAsset: Asset? {
        guard let zip = zipAsset else { return nil }
        return assets.first { $0.name == zip.name + ".sha256" }
    }
}

public enum Checksum {
    /// The hex digest in a GitHub asset `digest` such as `sha256:AB12…`, lowercased. Nil for
    /// anything else, including other algorithms.
    public static func parseDigest(_ digest: String?) -> String? {
        guard let digest else { return nil }
        let parts = digest.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0].lowercased() == "sha256" else { return nil }
        return validHex(parts[1])
    }

    /// The digest in a `.sha256` file: `<hex>  <file name>` (as `shasum` writes it) or just the hex.
    public static func parseSumFile(_ text: String) -> String? {
        guard let first = text.split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        return validHex(String(first))
    }

    private static func validHex(_ text: String) -> String? {
        let lower = text.lowercased()
        guard lower.count == 64, lower.allSatisfy({ $0.isHexDigit }) else { return nil }
        return lower
    }

    /// The SHA-256 of a file, as lowercase hex, read in pieces so a large file stays out of memory.
    public static func sha256(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

public enum UpdateCheck {
    /// The release, if it is newer than `current` and can actually be installed.
    public static func newer(than current: String, release: GitHubRelease) -> GitHubRelease? {
        guard release.draft != true, release.prerelease != true,
              let latest = release.version,
              let installed = AppVersion(current),
              latest > installed,
              release.zipAsset != nil
        else { return nil }
        return release
    }
}

/// The shell script that swaps one app bundle for another once the running app has quit.
/// Arguments: the PID to wait for, the new app, the app to replace, a folder to delete
/// afterwards (may be empty), a log file to write to (may be empty) and a file to write
/// "ok" or "failed" to (may be empty). The new copy is made beside the old one first, and the
/// old one is only moved aside, so a failed swap never leaves the user with nothing installed:
/// it puts the old one back and says so, and the app tells the person the next time it starts.
public enum AppSwap {
    public static let script = """
    PID="$1"; SRC="$2"; DST="$3"; TMP="$4"; LOG="${5:-/dev/null}"; STATE="$6"
    OPEN="${LYRICBAR_OPEN:-/usr/bin/open}"
    : >> "$LOG" 2>/dev/null || LOG=/dev/null
    say() { echo "$(/bin/date '+%F %T') $*" >> "$LOG" 2>/dev/null; }
    say "update: waiting for $PID, then $SRC -> $DST"
    i=0
    while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 150 ]; do sleep 0.2; i=$((i+1)); done
    NEW="$DST.new"; OLD="$DST.old"
    RESULT=failed
    /bin/rm -rf "$NEW" "$OLD" 2>/dev/null
    if /usr/bin/ditto "$SRC" "$NEW" 2>>"$LOG"; then
      /usr/bin/xattr -dr com.apple.quarantine "$NEW" 2>/dev/null
      if [ -e "$DST" ]; then
        if /bin/mv "$DST" "$OLD" 2>>"$LOG"; then
          if /bin/mv "$NEW" "$DST" 2>>"$LOG"; then
            RESULT=ok
            /bin/rm -rf "$OLD" 2>>"$LOG"
          else
            say "could not put the new app in place; putting the old one back"
            /bin/mv "$OLD" "$DST" 2>>"$LOG"
          fi
        else
          say "could not move the old app aside"
        fi
      elif /bin/mv "$NEW" "$DST" 2>>"$LOG"; then
        RESULT=ok
      else
        say "could not put the new app in place"
      fi
    else
      say "could not copy the new app"
    fi
    /bin/rm -rf "$NEW" 2>/dev/null
    say "update: $RESULT"
    if [ -n "$STATE" ]; then
      /bin/mkdir -p "$(/usr/bin/dirname "$STATE")" 2>/dev/null
      echo "$RESULT" > "$STATE" 2>/dev/null
    fi
    "$OPEN" "$DST"
    if [ -n "$TMP" ]; then /bin/rm -rf "$TMP"; fi
    """
}
