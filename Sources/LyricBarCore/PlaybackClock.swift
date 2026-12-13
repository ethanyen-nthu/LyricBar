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
