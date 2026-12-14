// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// How long to wait before looking a song up again after the lookup failed (the lyrics
/// server or the network didn't answer, as opposed to answering "not found").
public enum RetryPolicy {
    /// 3 s after the first failure, then 6, 12, 24 and 48 s from there on: right after a
    /// wake-up or a network change the first try often fails and the second works, so that
    /// is tried soon, while a server that is down isn't hammered.
    public static func delay(afterFailures failures: Int) -> TimeInterval {
        let steps = min(max(failures, 0), 4)
        return min(60, 3 * pow(2, Double(steps)))
    }
}
