// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The interface's text in other languages: `Resources/strings.tsv`, which the app has in itself. A line for every text, with the
/// English as it is in the source, then Traditional Chinese (Taiwan), Japanese and Korean, a tab between them; the first line
/// names the languages. Simplified Chinese is made from the Traditional; see `Translator.toSimplified`.
struct InterfaceText {
    private(set) var chinese: [String: String] = [:]
    private(set) var japanese: [String: String] = [:]
    private(set) var korean: [String: String] = [:]
    /// Lines that are not whole or say an English text a second time.
    private(set) var faults: [String] = []

    init(_ text: String) {
        for line in text.split(separator: "\n").dropFirst() {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4, chinese[parts[0]] == nil else { faults.append(String(line)); continue }
            chinese[parts[0]] = parts[1]
            japanese[parts[0]] = parts[2]
            korean[parts[0]] = parts[3]
        }
    }
}
