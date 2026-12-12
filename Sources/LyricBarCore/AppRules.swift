import Foundation

/// Hiding the lyrics while certain apps are in front (a video call, a presentation, a game).
public enum FrontAppRule {
    /// True when the app in front is one of the chosen ones. LyricBar's own windows never count,
    /// so Settings can be used to change the list.
    public static func hides(frontBundleID: String?, chosen: [String], ownBundleID: String?) -> Bool {
        guard let front = frontBundleID, !front.isEmpty, front != ownBundleID else { return false }
        return chosen.contains(front)
    }

    /// The list after adding an app: no duplicates, no empty names, and no more than `limit`.
    public static func adding(_ bundleID: String, to chosen: [String], limit: Int = 40) -> [String] {
        let id = bundleID.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty, !chosen.contains(id), chosen.count < limit else { return chosen }
        return chosen + [id]
    }
}

/// Opening the full-screen view by itself when the Mac has sat idle while music plays.
public enum IdleFullScreen {
    public enum Action: Equatable, Sendable {
        case nothing
        case open
        /// The person is back: close what idle opened.
        case close
    }

    /// `idle` is the seconds since the last key, click or movement. `openedByIdle` says
    /// whether the full-screen view on screen is one this rule opened. A view the person
    /// opened themselves is never closed by it, and one it closed (or that was closed
    /// by hand) is not opened again until the Mac has been used and left idle once more.
    public static func action(
        enabled: Bool,
        idle: TimeInterval,
        threshold: TimeInterval,
        playing: Bool,
        fullScreenShowing: Bool,
        openedByIdle: Bool,
        armed: Bool
    ) -> Action {
        if openedByIdle && fullScreenShowing && idle < 2 { return .close }
        guard enabled, armed, playing, !fullScreenShowing, threshold > 0, idle >= threshold else { return .nothing }
        return .open
    }
}

/// Full-screen lyrics over the lock screen. When the Mac is locked with music playing they come up
/// after a few seconds. The first key, click or movement takes them away, because the person is
/// about to sign in and needs the password field; they come back once the Mac has been left alone
/// for a while again. Signing in closes them.
public enum LockScreenLyrics {
    public enum Action: Equatable, Sendable {
        case nothing
        case open
        case close
    }

    public static func action(
        enabled: Bool,
        locked: Bool,
        playing: Bool,
        showing: Bool,
        shownByLock: Bool,
        touchedSinceLock: Bool,
        idle: TimeInterval
    ) -> Action {
        if showing && shownByLock {
            return (!locked || idle < 1.5) ? .close : .nothing
        }
        guard enabled, locked, playing, !showing else { return .nothing }
        let wait: TimeInterval = touchedSinceLock ? 20 : 4
        return idle >= wait ? .open : .nothing
    }
}

/// The current lyric line as text for the menu bar.
public enum MenuBarLyric {
    /// The line cut to `limit` characters with an ellipsis, with line breaks turned into spaces.
    public static func shorten(_ text: String, limit: Int = 30) -> String {
        let flat = text
            .split(whereSeparator: { $0.isNewline })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard limit > 1, flat.count > limit else { return flat }
        let cut = flat.prefix(limit - 1).trimmingCharacters(in: .whitespaces)
        return cut + "…"
    }
}
