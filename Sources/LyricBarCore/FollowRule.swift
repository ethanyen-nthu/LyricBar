// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// When LyricBar should move over to the other music app on its own.
///
/// It only goes by what the other app has announced (macOS lets any app hear those without
/// asking for permission), so an app that is merely open never triggers a permission prompt.
public enum FollowRule {
    /// What a music app puts in its announcement when it starts playing.
    public static let playingState = "Playing"

    /// True when the other app is playing and the one being followed is not, so the lyrics
    /// on screen would otherwise be for something that isn't being heard.
    ///
    /// - Parameters:
    ///   - enabled: the "Follow whichever app is playing" setting.
    ///   - otherRunning: whether the other app is open right now (an announcement that was
    ///     never followed by "stopped" must not count once the app has quit).
    ///   - otherLastState: the "Player State" of the other app's last announcement.
    ///   - currentRunning: whether the followed app is open.
    ///   - currentPlaying: whether the followed app is playing right now.
    ///   - sinceLastSwitch: seconds since LyricBar last switched on its own, so two apps
    ///     playing at once can't make it flip back and forth.
    public static func shouldSwitch(
        enabled: Bool,
        otherRunning: Bool,
        otherLastState: String?,
        currentRunning: Bool,
        currentPlaying: Bool,
        sinceLastSwitch: TimeInterval = .infinity
    ) -> Bool {
        guard enabled, otherRunning, otherLastState == playingState else { return false }
        if currentRunning && currentPlaying { return false }
        return sinceLastSwitch >= minimumGap
    }

    /// Shortest time between two automatic switches.
    public static let minimumGap: TimeInterval = 10

    /// Whether to tell the person the other app is playing, with the choice to switch
    /// (shown in the menu when switching on its own is off).
    public static func otherIsPlaying(otherRunning: Bool, otherLastState: String?) -> Bool {
        otherRunning && otherLastState == playingState
    }
}
