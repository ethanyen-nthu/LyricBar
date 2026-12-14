// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The pure rules behind lyric translation: which languages are on offer, which lines are
/// worth translating, and when a song is already in the language asked for. The translating
/// itself is done by Apple's Translation framework in the app.
public enum LyricTranslation {
    public struct Target: Equatable, Sendable {
        public let code: String
        /// How the language names itself, so it can be found in any interface language.
        public let name: String
    }

    /// The languages Apple's Translation offers as targets.
    public static let targets: [Target] = [
        Target(code: "en-US", name: "English"),
        Target(code: "zh-Hant", name: "繁體中文"),
        Target(code: "zh-Hans", name: "简体中文"),
        Target(code: "ja", name: "日本語"),
        Target(code: "ko", name: "한국어"),
        Target(code: "es", name: "Español"),
        Target(code: "fr", name: "Français"),
        Target(code: "de", name: "Deutsch"),
        Target(code: "it", name: "Italiano"),
        Target(code: "pt-BR", name: "Português (Brasil)"),
        Target(code: "ru", name: "Русский"),
        Target(code: "tr", name: "Türkçe"),
        Target(code: "id", name: "Bahasa Indonesia"),
        Target(code: "vi", name: "Tiếng Việt"),
        Target(code: "th", name: "ไทย"),
        Target(code: "ar", name: "العربية"),
        Target(code: "hi", name: "हिन्दी"),
        Target(code: "pl", name: "Polski"),
        Target(code: "nl", name: "Nederlands"),
        Target(code: "uk", name: "Українська"),
    ]

    /// Where translations go when none is chosen: the language the interface is shown in.
    public static func defaultTarget(for language: UILanguage) -> String {
        switch UILanguage.resolve(language) {
        case .traditionalChinese: return "zh-Hant"
        case .simplifiedChinese: return "zh-Hans"
        case .japanese: return "ja"
        case .korean: return "ko"
        default: return "en-US"
        }
    }

    /// The lines worth sending: those with at least one letter or digit. Gaps, "♪" and
    /// punctuation have nothing to translate.
    public static func translatable(_ texts: [String]) -> [(index: Int, text: String)] {
        var result: [(index: Int, text: String)] = []
        for (index, text) in texts.enumerated() {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasWords = trimmed.unicodeScalars.contains {
                CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
            }
            if hasWords { result.append((index, trimmed)) }
        }
        return result
    }

    /// A slice of the song to work out its language from: its first lines, up to `limit`
    /// characters.
    public static func detectionSample(_ texts: [String], limit: Int = 1200) -> String {
        var sample = ""
        for text in texts {
            if sample.count >= limit { break }
            if !sample.isEmpty { sample += "\n" }
            sample += text
        }
        return String(sample.prefix(limit))
    }

    /// True when `a` and `b` are the same language for translation's purposes: regions do
    /// not matter (en-US, en-GB), but Simplified and Traditional Chinese are different.
    public static func isSameLanguage(_ a: String, _ b: String) -> Bool {
        let x = parts(a), y = parts(b)
        guard x.language == y.language else { return false }
        if x.language == "zh" { return x.script == y.script }
        return true
    }

    /// A short, stable name for one song's lines and a target language, to remember the
    /// translations made for them.
    public static func cacheKey(texts: [String], target: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ string: String) {
            for byte in string.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01b3
            }
            hash ^= 0xff
            hash = hash &* 0x0000_0100_0000_01b3
        }
        mix(target)
        for text in texts { mix(text) }
        return String(hash, radix: 16) + "-" + String(texts.count)
    }

    /// Language and script of a code like "zh-Hant", "pt_BR" or "ja". Chinese without a
    /// script is taken as Simplified.
    static func parts(_ code: String) -> (language: String, script: String) {
        let pieces = code.replacingOccurrences(of: "_", with: "-").lowercased().split(separator: "-").map(String.init)
        let language = pieces.first ?? ""
        var script = pieces.dropFirst().first(where: { $0.count == 4 }) ?? ""
        if language == "zh" && script.isEmpty {
            let region = pieces.dropFirst().first(where: { $0.count == 2 }) ?? ""
            script = ["tw", "hk", "mo"].contains(region) ? "hant" : "hans"
        }
        return (language, script)
    }
}
