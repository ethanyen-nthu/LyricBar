// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The `lyricbar://` links that other tools (Shortcuts, Stream Deck, Raycast, a script with
/// `open`) can use to drive LyricBar. Every command is something the menu already does, and
/// none of them reads or sends anything.
///
///     lyricbar://fullscreen        toggle full-screen lyrics   (…/on and …/off set it)
///     lyricbar://lyrics            toggle the floating lyrics  (…/on and …/off set it)
///     lyricbar://topbar            toggle the top bar          (…/on and …/off set it)
///     lyricbar://reload            look for this song's lyrics again
///     lyricbar://offset?by=0.5     move this song's lyrics later (negative = earlier), up to 5 s
///     lyricbar://settings          open Settings
public enum LyricBarURL {
    public enum Switch: Equatable, Sendable {
        case toggle, on, off
    }

    public enum Command: Equatable, Sendable {
        case fullScreen(Switch)
        case floatingLyrics(Switch)
        case topBar(Switch)
        /// The master switch: the whole app on or off.
        case power(Switch)
        case reload
        case offset(Double)
        case settings
    }

    public static let scheme = "lyricbar"

    /// The command a link stands for, or nil when it isn't one LyricBar knows.
    public static func parse(_ url: URL) -> Command? {
        guard url.scheme?.lowercased() == scheme, let host = url.host?.lowercased() else { return nil }
        let state = url.pathComponents.dropFirst().first?.lowercased()
        func switchValue() -> Switch? {
            switch state {
            case nil: return .toggle
            case "on": return .on
            case "off": return .off
            case "toggle": return .toggle
            default: return nil
            }
        }
        switch host {
        case "fullscreen":
            return switchValue().map(Command.fullScreen)
        case "lyrics":
            return switchValue().map(Command.floatingLyrics)
        case "topbar":
            return switchValue().map(Command.topBar)
        case "power":
            return switchValue().map(Command.power)
        case "reload":
            return .reload
        case "settings":
            return .settings
        case "offset":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard let raw = items.first(where: { $0.name == "by" })?.value,
                  let seconds = Double(raw), seconds.isFinite, abs(seconds) <= 5 else { return nil }
            return .offset((seconds * 10).rounded() / 10)
        default:
            return nil
        }
    }
}
