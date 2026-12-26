// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation
import MachO

/// The files `Package.swift` has the linker put into the program itself.
enum Embedded {
    /// The small networks for hearing words.
    static var words: Data? { section("__words") }
    /// How common words are pronounced.
    static var sounds: String? { section("__sounds").flatMap { String(data: $0, encoding: .utf8) } }

    private static func section(_ name: String) -> Data? {
        // The program is always the first image.
        guard let header = _dyld_get_image_header(0) else { return nil }
        var size: UInt = 0
        let start = header.withMemoryRebound(to: mach_header_64.self, capacity: 1) { getsectiondata($0, "__LYRICBAR", name, &size) }
        guard let start, size > 0 else { return nil }
        return Data(bytes: start, count: Int(size))
    }
}
