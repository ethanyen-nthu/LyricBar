// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// When to try the sound effects again after they could not start, or were taken away because nothing came
/// through. A Mac that has just started, or has just woken, often has no output device or no working sound
/// system for the first seconds, so a first failure says little; trying again a few times, a little later
/// each time, is what spares the person from switching the effects off and on by hand.
public enum EffectRetryPlan {
    /// Seconds to wait before each further attempt.
    public static let delays: [TimeInterval] = [3, 8, 20, 45]

    /// How many attempts a failure that mutes the music while it is judged may have: the music is silent
    /// for the few seconds the effects are tried, so this does not go on.
    public static let mutingAttempts = 1

    /// Seconds to wait before attempt number `attempt` (0 for the first retry), or nil when enough have been made.
    public static func delay(attempt: Int, limit: Int = EffectRetryPlan.delays.count) -> TimeInterval? {
        guard attempt >= 0, attempt < min(limit, EffectRetryPlan.delays.count) else { return nil }
        return delays[attempt]
    }
}
