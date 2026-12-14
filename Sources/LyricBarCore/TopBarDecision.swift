// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// When the top bar is wanted and when it is actually on screen. Kept apart from the
/// window code so the rules can be tested.
public enum TopBarDecision {
    public struct Result: Equatable, Sendable {
        /// The bar is the one showing lyrics right now (the floating window may step aside).
        public var wanted: Bool
        /// The bar is drawn: wanted, and the pointer is not at the top edge asking for the menu bar.
        public var visible: Bool
    }

    /// - Parameters:
    ///   - hasContent: there are lyrics, or a hint, worth putting up.
    ///   - onlyWhenMenuBarHidden: the person asked for the bar only while the menu bar is hidden.
    ///   - menuBarHidden: what the menu bar check found; nil when it was not made.
    ///   - pointerAtTop: the pointer is at the top edge, which slides the menu bar down and
    ///     would fool the check, so the last answer stands.
    ///   - previouslyWanted: the answer from the last time the pointer was away from the top.
    public static func decide(
        hasContent: Bool,
        onlyWhenMenuBarHidden: Bool,
        menuBarHidden: Bool?,
        pointerAtTop: Bool,
        previouslyWanted: Bool
    ) -> Result {
        if pointerAtTop { return Result(wanted: previouslyWanted, visible: false) }
        var wanted = hasContent
        if hasContent && onlyWhenMenuBarHidden {
            // An unreadable menu bar is treated as showing: better to leave it alone than cover it.
            wanted = menuBarHidden ?? false
        }
        return Result(wanted: wanted, visible: wanted)
    }

    /// How often to look at the screen: quickly while there are lyrics to place, slowly
    /// while there is nothing to show, so an idle bar costs next to nothing.
    public static func pollInterval(hasContent: Bool) -> TimeInterval {
        hasContent ? 0.12 : 0.6
    }
}
