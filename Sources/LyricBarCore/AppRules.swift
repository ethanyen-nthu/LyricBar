// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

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

    /// `idle` is the seconds since the last key, click or movement. `touchIdle` is the same for
    /// whatever should count as the person coming back (all of those, or only a key, click or scroll,
    /// so a bumped desk does not end it); it defaults to `idle`. `openedByIdle` says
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
        armed: Bool,
        touchIdle: TimeInterval? = nil
    ) -> Action {
        if openedByIdle && fullScreenShowing && (touchIdle ?? idle) < 2 { return .close }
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

/// What to do when a lyric window is ordered in but the system is not drawing it, which is
/// what happens when macOS leaves it out of another app's full-screen Space.
///
/// The window is looked at about twice a second while it should be showing. The first miss
/// is answered gently (order it in again, since a Space may still be sliding in), the second
/// by stepping the Dock icon aside when there is one (macOS keeps a regular app's windows out
/// of other apps' full-screen Spaces), then by registering the window with the Space again.
public enum DrawRecovery {
    public enum Action: Equatable, Sendable {
        /// Nothing is wrong.
        case nothing
        /// Order the window in again.
        case orderAgain
        /// Become an app without a Dock icon, then order the window in again.
        case dockIconAside
        /// Clear and set the window's Space behaviour, then order it in again.
        case registerAgain
    }

    /// - Parameters:
    ///   - failures: how many checks in a row found the window not drawn, this one included; 0 when it is drawn.
    ///   - canStepDockAside: the Dock icon is on, the app is still a regular one, and the person is not in LyricBar's own window.
    public static func action(failures: Int, canStepDockAside: Bool) -> Action {
        switch failures {
        case ..<1: return .nothing
        case 1: return .orderAgain
        case 2: return canStepDockAside ? .dockIconAside : .registerAgain
        default: return failures % 3 == 0 ? .registerAgain : .orderAgain
        }
    }

    /// Whether this miss is worth a line in the report: the first few, then now and then, so a
    /// window that never comes back doesn't fill the log.
    public static func worthLogging(failures: Int) -> Bool {
        failures <= 4 || failures % 20 == 0
    }
}
