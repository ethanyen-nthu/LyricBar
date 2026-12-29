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
        // Without the names of its functions, which only a debugger reads: they were a third of the app. Its windows and
        // menus are made small rather than fast; the sound, the hearing and the lyrics are in LyricBarCore, made fast.
        .executableTarget(name: "LyricBar", dependencies: ["LyricBarCore", "LyricBarFiles"],
                          swiftSettings: [.unsafeFlags(["-Osize"], .when(configuration: .release))],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-x", "-Xlinker", "-S", "-Xlinker", "-no_exported_symbols"], .when(configuration: .release))]),
        // The networks and lists the app needs, put into the program itself. They are looked for from the top of the repository.
        .target(name: "LyricBarFiles", cSettings: [.unsafeFlags(["-I", Context.packageDirectory])]),
        .testTarget(name: "LyricBarCoreTests", dependencies: ["LyricBarCore"]),
    ],
    swiftLanguageVersions: [.v5]
)
