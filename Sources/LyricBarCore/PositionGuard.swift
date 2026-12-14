// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Notices a player that says it is playing but keeps reporting the very same position. Real
/// playback never stands still to the millisecond for a second, so such a read says nothing
/// about where the song is; trusting it would hold the lyrics on one line. The caller keeps
/// counting from the last read that moved.
public struct FrozenPositionGuard: Sendable {
    private var trackID: String?
    private var position = 0.0
    private var at = 0.0

    public init() {}

    /// Forget the last read: after the player announced a change, or a different app was chosen.
    public mutating func reset() { trackID = nil }

    /// True when this read repeats the last one and should be ignored.
    /// - Parameters:
    ///   - playing: the player says it is playing now.
    ///   - wasPlaying: it was playing at the previous read too (a resume after a pause is not a repeat).
    ///   - at: when the position was read, in seconds on any steady clock.
    public mutating func isFrozen(trackID: String, position: Double, at: Double, playing: Bool, wasPlaying: Bool) -> Bool {
        if self.trackID == trackID, abs(self.position - position) < 0.002 {
            // The same position as the last read that moved; that read stays the reference.
            return playing && wasPlaying && at - self.at > 0.9
        }
        self.trackID = trackID
        self.position = position
        self.at = at
        return false
    }
}
