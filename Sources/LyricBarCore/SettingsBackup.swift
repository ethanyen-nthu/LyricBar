// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// A settings file people can keep, move to another Mac or share: their look, hotkeys and
/// per-song timings. The settings themselves are LyricBar's own JSON; this wraps them with a
/// name and a version so a file that isn't ours is turned down instead of half-loaded.
public enum SettingsBackup {
    public static let format = "LyricBar settings"
    public static let version = 1
    /// Real settings are a few kilobytes, a lot of per-song timings a few hundred.
    public static let maxBytes = 2_000_000

    /// The file's bytes for these settings (`preferencesJSON` is what LyricBar saves).
    public static func wrap(preferencesJSON: Data, appVersion: String, now: Date = Date()) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: preferencesJSON) as? [String: Any] else { return nil }
        let file: [String: Any] = [
            "format": format,
            "version": version,
            "app": appVersion,
            "exported": ISO8601DateFormatter().string(from: now),
            "preferences": object,
        ]
        return try? JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys])
    }

    /// The settings inside a file, or nil when it is too big, isn't one of ours, or comes from
    /// a newer format than this LyricBar understands.
    public static func unwrap(_ data: Data) -> Data? {
        guard data.count <= maxBytes,
              let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              file["format"] as? String == format,
              let fileVersion = file["version"] as? Int, fileVersion >= 1, fileVersion <= version,
              let preferences = file["preferences"] as? [String: Any]
        else { return nil }
        return try? JSONSerialization.data(withJSONObject: preferences)
    }
}
