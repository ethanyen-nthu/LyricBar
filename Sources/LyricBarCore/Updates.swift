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

        enum CodingKeys: String, CodingKey {
            case name, size
            case downloadURL = "browser_download_url"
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
/// Arguments: the PID to wait for, the new app, the app to replace, and a folder to delete
/// afterwards (may be empty). The new copy is made beside the old one first, so a failed
/// copy never leaves the user with nothing installed.
public enum AppSwap {
    public static let script = """
    PID="$1"; SRC="$2"; DST="$3"; TMP="$4"
    OPEN="${LYRICBAR_OPEN:-/usr/bin/open}"
    i=0
    while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 150 ]; do sleep 0.2; i=$((i+1)); done
    NEW="$DST.new"
    /bin/rm -rf "$NEW"
    if /usr/bin/ditto "$SRC" "$NEW"; then
      /usr/bin/xattr -dr com.apple.quarantine "$NEW" 2>/dev/null
      /bin/rm -rf "$DST" && /bin/mv "$NEW" "$DST"
    fi
    /bin/rm -rf "$NEW"
    "$OPEN" "$DST"
    if [ -n "$TMP" ]; then /bin/rm -rf "$TMP"; fi
    """
}
