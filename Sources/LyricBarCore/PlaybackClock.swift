// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Small pieces of arithmetic the menu bar panel shows: the time played, how far along a song
/// is, and the shift of its lyrics.
public enum PlaybackClock {
    /// "3:07", or "1:02:09" for an hour or more. A negative or unknown time reads "0:00".
    public static func text(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let whole = Int(seconds.rounded())
        if whole >= 3600 { return String(format: "%d:%02d:%02d", whole / 3600, (whole / 60) % 60, whole % 60) }
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    /// The time played and the time left as two whole-second counts that always add up to the
    /// length of the song. Rounding each one on its own does not: 3:55.6 played of a 4:47.4 song
    /// gave "3:56" and "-0:51", a second short of the 4:47 on the player's own display.
    public static func counts(position: Double, duration: Double) -> (played: Int, left: Int) {
        guard duration.isFinite, duration > 0 else {
            return (position.isFinite && position > 0 ? Int(position.rounded(.down)) : 0, 0)
        }
        let total = max(1, Int(duration.rounded()))
        let played = position.isFinite ? min(max(Int(position.rounded(.down)), 0), total) : 0
        return (played, total - played)
    }

    /// "1:23" for a count of whole seconds, "1:02:09" from an hour on.
    /// Where a song is `elapsed` seconds after it was at `position`, playing at `rate` times normal
    /// speed (a video slowed to 0.8 moves 0.8 seconds of song per second). Never past the end, and
    /// never backwards; a rate that makes no sense counts as normal speed.
    public static func advance(position: Double, elapsed: Double, rate: Double, duration: Double) -> Double {
        let speed = rate.isFinite && rate >= 0.1 && rate <= 4 ? rate : 1
        let moved = position + max(0, elapsed.isFinite ? elapsed : 0) * speed
        return duration > 0 ? min(moved, duration) : moved
    }

    public static func text(wholeSeconds: Int) -> String {
        let whole = max(0, wholeSeconds)
        if whole >= 3600 { return String(format: "%d:%02d:%02d", whole / 3600, (whole / 60) % 60, whole % 60) }
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    /// "1:23" and "-2:41" for the two ends of a song's bar. The left side reads "-:--" while the
    /// length is not known.
    public static func readout(position: Double, duration: Double) -> (played: String, left: String) {
        let c = counts(position: position, duration: duration)
        let known = duration.isFinite && duration > 0
        return (text(wholeSeconds: c.played), known ? "-" + text(wholeSeconds: c.left) : "-:--")
    }

    /// How far along, from 0 to 1. Zero while the length is not known.
    public static func fraction(position: Double, duration: Double) -> Double {
        guard position.isFinite, duration.isFinite, duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    /// The time a click or a drag at `fraction` of a bar stands for, never past the last half second.
    public static func time(atFraction fraction: Double, duration: Double) -> Double {
        guard fraction.isFinite, duration.isFinite, duration > 0 else { return 0 }
        let clamped = min(max(fraction, 0), 1)
        return min(clamped * duration, max(duration - 0.5, 0))
    }

    /// The shift of a song's lyrics as it is shown: "+0.5 s", "-1.0 s", "0.0 s".
    public static func offsetText(_ seconds: Double) -> String {
        guard seconds.isFinite, abs(seconds) >= 0.05 else { return "0.0 s" }
        return String(format: "%+.1f s", seconds)
    }
}

extension TrackList {
    /// Which song of a list a press of "next" or "back" goes to, or nil when there is no song that way.
    /// As in any player, "back" returns to the start of the song playing unless it has only just begun.
    public static func skipTarget(in entries: [Entry], current: Int, playedSeconds: Double, forward: Bool, restartAfter: Double = 3) -> Int? {
        guard entries.indices.contains(current) else { return nil }
        if forward { return current + 1 < entries.count ? current + 1 : nil }
        if playedSeconds > restartAfter || current == 0 { return current }
        return current - 1
    }
}
