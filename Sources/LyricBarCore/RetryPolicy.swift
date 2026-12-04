import Foundation

/// How long to wait before looking a song up again after the lookup failed (the lyrics
/// server or the network didn't answer, as opposed to answering "not found").
public enum RetryPolicy {
    /// 8 s after the first failure, then 16, 32 and 60 s from there on: a flaky connection
    /// is retried soon, and a server that is down isn't hammered.
    public static func delay(afterFailures failures: Int) -> TimeInterval {
        let steps = min(max(failures, 0), 4)
        return min(60, 8 * pow(2, Double(steps)))
    }
}
