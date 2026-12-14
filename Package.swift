// swift-tools-version:5.9
// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu
import PackageDescription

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
        .executableTarget(name: "LyricBar", dependencies: ["LyricBarCore"]),
        .testTarget(name: "LyricBarCoreTests", dependencies: ["LyricBarCore"]),
    ],
    swiftLanguageVersions: [.v5]
)
