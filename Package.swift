// swift-tools-version:5.9
// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu
import PackageDescription

/// Files that go into the program itself, in a part of their own (`Embedded.swift`). Whoever builds the app gets them that way:
/// the signed releases are built elsewhere, and what only a script here copied next to the program was missing from them.
func embedded(_ files: [(name: String, path: String)]) -> [LinkerSetting] {
    [.unsafeFlags(files.flatMap { file in
        ["-sectcreate", "__LYRICBAR", file.name, Context.packageDirectory + "/" + file.path].flatMap { ["-Xlinker", $0] }
    })]
}

let package = Package(
    name: "LyricBar",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "LyricBar", targets: ["LyricBar"]),
    ],
    targets: [
        // Pure-Foundation logic: LRC parsing, lyric sync, LRCLIB client, cache.
        .target(name: "LyricBarCore"),
        // The macOS app: Spotify bridge, overlay, menu bar, settings.
        .executableTarget(name: "LyricBar", dependencies: ["LyricBarCore"], linkerSettings: embedded([
            // The networks that hear when each word is sung (scripts/word-model), the pronunciations, and the notices of others' work.
            ("__words", "Resources/words.model"), ("__sounds", "Resources/words.sounds"), ("__notices", "THIRD-PARTY.md"),
        ])),
        .testTarget(name: "LyricBarCoreTests", dependencies: ["LyricBarCore"]),
    ],
    swiftLanguageVersions: [.v5]
)
