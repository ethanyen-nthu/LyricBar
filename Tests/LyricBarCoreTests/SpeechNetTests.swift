// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Accelerate
import XCTest
@testable import LyricBarCore

final class SpeechNetTests: XCTestCase {
    /// The same numbers as the script that packed it says, on a hummed tune.
    func testTheLargeNetworkIsReadAsItWasPacked() throws {
        guard let path = ProcessInfo.processInfo.environment["LYRICBAR_SPEECH"] else { throw XCTSkip("set LYRICBAR_SPEECH to the packed network") }
        let net = try XCTUnwrap(SpeechNet(file: URL(fileURLWithPath: path)))
        var phase = 0.0
        let tune = (0..<64_000).map { i -> Float in
            let t = Double(i) / 16_000, f = 140 + 40 * (t * 2).rounded(.down).truncatingRemainder(dividingBy: 3)
            phase += 2 * Double.pi * f / 16_000
            var x = 0.0
            for k in 1..<20 {
                let pitch = Double(k) * f, a = (pitch - 700) / 200, b = (pitch - 1200) / 250
                x += sin(Double(k) * phase) / Double(k) * (1 / (1 + a * a) + 1 / (1 + b * b) + 0.1)
            }
            return Float(x * (0.6 + 0.4 * sin(2 * Double.pi * 3 * t)))
        }
        let chosen = [SpeechNet.nothing, SpeechNet.gap] + ["a", "o", "m", "我"].compactMap { net.letters[$0] }
        XCTAssertEqual(chosen.count, 6)
        let began = Date()
        let out = net.hear(tune, chosen: chosen)
        print(String(format: "SPEECH the large network took %.2f s for 4 s", Date().timeIntervalSince(began)))
        XCTAssertEqual(out.count, 199 * 6)
        let expected: [Int: [Float]] = [
            5: [-0.245, -5.836, -9.527, -10.2, -11.446, -13.341], 50: [-0.076, -6.205, -10.526, -10.87, -11.234, -14.79],
            100: [-0.085, -5.807, -10.078, -10.762, -11.159, -14.924], 190: [-0.164, -7.639, -9.336, -10.477, -10.227, -14.459],
        ]
        for (t, row) in expected { for i in 0..<6 { XCTAssertEqual(out[t * 6 + i], row[i], accuracy: 0.1, "step \(t), \(i)") } }
        XCTAssertEqual(net.spelled(["Déjà 我們 don't"]).map { $0.map(\.count) }, [[4, 1, 1, 4]])
    }

    /// Where the time goes, for 24 seconds of sound.
    func testHowLongItTakes() throws {
        guard let path = ProcessInfo.processInfo.environment["LYRICBAR_SPEECH"] else { throw XCTSkip("set LYRICBAR_SPEECH to the packed network") }
        let net = try XCTUnwrap(SpeechNet(file: URL(fileURLWithPath: path)))
        func time(_ name: String, _ work: () -> Void) {
            work()
            let began = Date()
            work()
            print(String(format: "SPEECH %@: %.2f s", name, Date().timeIntervalSince(began)))
        }
        let sound = (0..<384_000).map { Float(sin(Double($0) * 0.08) + sin(Double($0) * 0.031)) }
        time("24 s of sound") { _ = net.hear(sound, chosen: [0, 4]) }
        SpeechNet.clock = [:]
        _ = net.hear(sound, chosen: [0, 4])
        for (name, spent) in (SpeechNet.clock ?? [:]).sorted(by: { $0.value > $1.value }) { print(String(format: "SPEECH   %@ %.2f s", name, spent)) }
    }
}
