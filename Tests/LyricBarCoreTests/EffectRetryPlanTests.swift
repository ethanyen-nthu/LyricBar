// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class EffectRetryPlanTests: XCTestCase {
    func testEachRetryWaitsLongerThanTheLast() {
        let waits = (0..<EffectRetryPlan.delays.count).compactMap { EffectRetryPlan.delay(attempt: $0) }
        XCTAssertEqual(waits.count, EffectRetryPlan.delays.count)
        XCTAssertEqual(waits, waits.sorted())
        XCTAssertEqual(Set(waits).count, waits.count, "no two waits the same")
    }

    func testItStopsAfterTheLastDelay() {
        XCTAssertNil(EffectRetryPlan.delay(attempt: EffectRetryPlan.delays.count))
        XCTAssertNil(EffectRetryPlan.delay(attempt: -1))
    }

    func testAFailureThatMutesTheMusicHasFewerAttempts() {
        XCTAssertNotNil(EffectRetryPlan.delay(attempt: 0, limit: EffectRetryPlan.mutingAttempts))
        XCTAssertNotNil(EffectRetryPlan.delay(attempt: EffectRetryPlan.mutingAttempts - 1, limit: EffectRetryPlan.mutingAttempts))
        XCTAssertNil(EffectRetryPlan.delay(attempt: EffectRetryPlan.mutingAttempts, limit: EffectRetryPlan.mutingAttempts))
    }

    func testTheFirstRetryComesSoonEnoughToNotBeNoticed() throws {
        XCTAssertLessThanOrEqual(try XCTUnwrap(EffectRetryPlan.delay(attempt: 0)), 5)
    }
}
