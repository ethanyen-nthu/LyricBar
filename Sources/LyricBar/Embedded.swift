// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation
import LyricBarFiles
import MachO

/// The files that are in the program itself (`LyricBarFiles`).
enum Embedded {
    /// The small networks for hearing words.
    static var words: Data? { section("__words") }
    /// How common words are pronounced.
    static var sounds: String? { section("__sounds").flatMap { String(data: $0, encoding: .utf8) } }
    /// The interface's text in other languages.
    static var strings: String? { section("__strings").flatMap { String(data: $0, encoding: .utf8) } }

    private static func section(_ name: String) -> Data? { lyricbar_has_files() == 1 ? inMemory(name) : inFile(name) }

    /// In this half of the program, which the system has in memory already.
    private static func inMemory(_ name: String) -> Data? {
        // The program is always the first image.
        guard let header = _dyld_get_image_header(0) else { return nil }
        var size: UInt = 0
        let start = header.withMemoryRebound(to: mach_header_64.self, capacity: 1) { getsectiondata($0, "__LYRICBAR", name, &size) }
        guard let start, size > 0 else { return nil }
        return Data(bytesNoCopy: start, count: Int(size), deallocator: .none)
    }

    /// In the half for Apple chips, read from the program's file: for the half that runs on Intel.
    static func inFile(_ name: String) -> Data? {
        guard let url = Bundle.main.executableURL, let file = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        return section("__LYRICBAR", name, of: file)
    }

    /// The layout is Apple's: a list of the halves (big-endian), then for each its load commands, and in those the sections.
    private static func section(_ segment: String, _ name: String, of file: Data) -> Data? {
        func number(_ at: Int, big: Bool = false) -> Int? {
            guard at >= 0, at + 4 <= file.count else { return nil }
            var value = 0
            for i in 0..<4 {
                let byte = Int(file[file.startIndex + at + i])
                value |= byte << (8 * (big ? 3 - i : i))
            }
            return value
        }
        func text(_ at: Int) -> String? {
            guard at >= 0, at + 16 <= file.count else { return nil }
            return String(decoding: file[(file.startIndex + at)..<(file.startIndex + at + 16)].prefix { $0 != 0 }, as: UTF8.self)
        }
        let apple = 0x0100_000C
        var start = 0
        if number(0, big: true) == 0xCAFE_BABE {
            guard let count = number(4, big: true), count < 16,
                  let half = (0..<count).first(where: { number(8 + 20 * $0, big: true) == apple }), let at = number(16 + 20 * half, big: true) else { return nil }
            start = at
        }
        guard number(start) == 0xFEED_FACF, number(start + 4) == apple, let commands = number(start + 16), commands < 1000 else { return nil }
        var at = start + 32
        for _ in 0..<commands {
            guard let kind = number(at), let length = number(at + 4), length >= 8 else { return nil }
            if kind == 0x19, text(at + 8) == segment, let count = number(at + 64), count < 100 {
                for n in 0..<count where text(at + 72 + 80 * n) == name {
                    let entry = at + 72 + 80 * n
                    guard let size = number(entry + 40), let offset = number(entry + 48), start + offset + size <= file.count else { return nil }
                    return file.subdata(in: (file.startIndex + start + offset)..<(file.startIndex + start + offset + size))
                }
            }
            at += length
        }
        return nil
    }
}
