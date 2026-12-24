// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// When the key finder answers, and when it changes its mind. The numbers were picked by playing 740 real songs
/// through it a second at a time: the first answer comes after about 3 seconds for most of them and within 8.5
/// for nine in ten, and about one song in four is corrected later.
enum KeyPolicy {
    /// The sooner it is, the surer it has to be; by eight seconds the best guess is better than none.
    static func answers(chance: Double, after seconds: Double) -> Bool {
        (seconds >= 1.5 && chance >= 0.8) || (seconds >= 3 && chance >= 0.6) || (seconds >= 6 && chance >= 0.45) || seconds >= 8
    }

    /// `times` is how many looks in a row (one every 1.4 seconds) the other key has been ahead. A key remembered
    /// from the last time this song played is only given up for a much better one.
    static func changes(to other: Double, from current: Double, times: Int, after seconds: Double, hinted: Bool) -> Bool {
        let lead = other - current
        if hinted { return seconds >= 8 && times >= 4 && lead >= 0.6 }
        return (times >= 3 && lead >= 0.3) || (times >= 2 && lead >= 0.55)
    }
}
