// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

/// The full-screen lyrics drawn straight from the views, with no window and no player: one
/// still for each look, and the numbered frames the README's demo is made from.
extension ScreenshotRunner {
    /// Original sample lines, written for the demo. Not from any real song.
    private static let sampleTexts: [String] = [
        "Neon rivers on the avenue",
        "I count the streetlights till you call",
        "Every window hums a melody",
        "Hold the night a little longer",
        "We were never meant to sleep",
        "Turn it up and let it ring",
        "Neon rivers on the avenue",
        "Take me where the morning starts",
        "Every window hums a melody",
        "Hold the night a little longer",
    ]

    private static let secondsPerLine = 2.2

    private static var sampleLines: [LyricLine] {
        sampleTexts.enumerated().map { LyricLine(id: $0.offset, time: Double($0.offset) * secondsPerLine, text: $0.element) }
    }

    /// A made-up cover, so the stills show what the cover-driven looks do with real colours.
    private static func sampleCover() -> NSImage {
        NSImage(size: NSSize(width: 512, height: 512), flipped: false) { rect in
            let stops = [
                NSColor(srgbRed: 0.96, green: 0.33, blue: 0.36, alpha: 1),
                NSColor(srgbRed: 0.99, green: 0.70, blue: 0.28, alpha: 1),
                NSColor(srgbRed: 0.33, green: 0.24, blue: 0.64, alpha: 1),
            ]
            NSGradient(colors: stops)?.draw(in: rect, angle: 50)
            NSColor(white: 1, alpha: 0.92).setFill()
            NSBezierPath(ovalIn: NSRect(x: 150, y: 190, width: 212, height: 212)).fill()
            NSColor(srgbRed: 0.20, green: 0.14, blue: 0.40, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 216, y: 256, width: 80, height: 80)).fill()
            return true
        }
    }

    /// A scene at `position` seconds into the sample song.
    private func sampleScene(style: FullScreenStyle, position: Double, time: Double, cover: NSImage, blurred: NSImage?, palette: [PaletteColor]) -> FullScreenScene {
        let lines = Self.sampleLines
        var scene = FullScreenScene()
        scene.style = style
        scene.lively = true
        scene.lines = lines
        scene.title = "Neon Avenue"
        scene.artist = "Sample Artist"
        scene.progress = min(position / 60, 1)
        scene.artwork = cover
        scene.blurred = blurred
        scene.palette = palette
        scene.time = time
        scene.now = Date(timeIntervalSinceReferenceDate: 0)
        scene.showClock = false
        if let index = LyricSync.currentIndex(in: lines, at: position) {
            scene.activeIndex = index
            let since = position - lines[index].time
            scene.sinceLineStart = since
            scene.fraction = LineProgress.fraction(index: index, in: lines, at: position)
            // The column glides to the new line over the first 0.6 seconds.
            let t = min(max(since / 0.6, 0), 1)
            let eased = t * t * (3 - 2 * t)
            scene.center = Double(index) - (1 - eased)
        }
        return scene
    }

    @discardableResult
    private func writePNG<V: View>(_ view: V, size: CGSize, to url: URL) -> Bool {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            print("could not render \(url.lastPathComponent)")
            return false
        }
        do {
            try png.write(to: url)
            return true
        } catch {
            print("failed \(url.lastPathComponent): \(error.localizedDescription)")
            return false
        }
    }

    func renderFullScreen() {
        let cover = Self.sampleCover()
        let blurred = FullScreenArtModel.blurredCopy(of: cover)
        let palette: [PaletteColor]
        if let pixels = FullScreenArtModel.pixels(of: cover, side: 32) {
            palette = ArtworkPalette.colors(rgba: pixels, width: 32, height: 32, count: 4)
        } else {
            palette = FullScreenScene.demoPalette
        }

        // One still for each look, in the middle of the third line.
        let stillSize = CGSize(width: 1280, height: 720)
        for style in FullScreenStyle.allCases {
            let scene = sampleScene(style: style, position: 2.2 * 2 + 1.1, time: 40, cover: cover, blurred: blurred, palette: palette)
            if writePNG(FullScreenStage(scene: scene, size: stillSize), size: stillSize, to: folder.appendingPathComponent("fullscreen-\(style.rawValue).png")) {
                print("wrote fullscreen-\(style.rawValue).png")
            }
        }

        // The newer options, a few at a time, so each one can be looked at.
        let variants: [(name: String, style: FullScreenStyle, edit: (inout FullScreenScene) -> Void)] = [
            ("colour-times", .glow, { scene in
                scene.wordEffect = .colour
                scene.showCover = true
                scene.showTimes = true
                scene.elapsed = 74
                scene.duration = 215
            }),
            ("fill-zoom", .stage, { scene in
                scene.wordEffect = .fill
                scene.lineEffect = .zoom
                scene.showTimes = true
                scene.elapsed = 74
                scene.duration = 215
            }),
            ("serif-few", .poster, { scene in
                scene.fontDesign = .serif
                scene.reach = .few
                scene.showCover = true
                scene.textScale = 1.1
            }),
            ("break-glow", .glow, { scene in
                scene.activeIndex = 2
                scene.fraction = 1
                scene.sinceLineStart = 6
                scene.breakElapsed = 4.5
                scene.breakLength = 9
                scene.center = 2.5
            }),
            ("break-poster", .poster, { scene in
                scene.activeIndex = 2
                scene.fraction = 1
                scene.sinceLineStart = 6
                scene.breakElapsed = 7
                scene.breakLength = 9
                scene.center = 2.5
            }),
            ("arranged-stage", .stage, { scene in
                // The lyrics on the left, the cover on the far right.
                scene.layout.lyrics = StageOffset(dx: -0.387, dy: 0, scale: 1)
                scene.layout.cover = StageOffset(dx: 0.571, dy: 0, scale: 0.9)
                scene.lyricsAlign = .left
                scene.showTimes = true
                scene.elapsed = 74
                scene.duration = 215
            }),
            ("sound-bars", .stage, { scene in
                scene.bars = SpectrumAnalyzer.animated(time: 6.4, playing: true)
                scene.showTimes = true
                scene.elapsed = 74
                scene.duration = 215
            }),
            ("sound-bars-moved", .glow, { scene in
                // Dragged up to the right of the lyrics, bigger.
                scene.bars = SpectrumAnalyzer.animated(time: 2.1, playing: true)
                scene.layout.bars = StageOffset(dx: 0.30, dy: -0.30, scale: 1.4)
            }),
            ("arranged-glow", .glow, { scene in
                scene.showCover = true
                scene.showTimes = true
                scene.showClock = true
                scene.elapsed = 74
                scene.duration = 215
                scene.layout.lyrics = StageOffset(dx: 0.18, dy: -0.05, scale: 1)
                scene.layout.info = StageOffset(dx: 0.5, dy: -0.78, scale: 1.3)
                scene.layout.cover = StageOffset(dx: 0.5, dy: -0.78, scale: 1.3)
                scene.lyricsAlign = .left
            }),
            ("one-breathing", .abstract, { scene in
                scene.reach = .one
                scene.lineEffect = .breathe
                scene.wordEffect = .plain
                scene.dim = 0.25
            }),
        ]
        for variant in variants {
            var scene = sampleScene(style: variant.style, position: 2.2 * 2 + 1.1, time: 40, cover: cover, blurred: blurred, palette: palette)
            variant.edit(&scene)
            let file = "fullscreen-opt-\(variant.name).png"
            if writePNG(FullScreenStage(scene: scene, size: stillSize), size: stillSize, to: folder.appendingPathComponent(file)) {
                print("wrote \(file)")
            }
        }

        // The outlines shown while the parts are being arranged.
        var arrangeScene = sampleScene(style: .glow, position: 2.2 * 2 + 1.1, time: 40, cover: cover, blurred: blurred, palette: palette)
        arrangeScene.showCover = true
        arrangeScene.showTimes = true
        arrangeScene.showClock = true
        arrangeScene.elapsed = 74
        arrangeScene.duration = 215
        let outlined = StageEditor { _, _, _ in }
        if writePNG(FullScreenStage(scene: arrangeScene, size: stillSize, edit: outlined), size: stillSize, to: folder.appendingPathComponent("fullscreen-opt-arrange-outline.png")) {
            print("wrote fullscreen-opt-arrange-outline.png")
        }
        var arrangeStage = sampleScene(style: .stage, position: 2.2 * 2 + 1.1, time: 40, cover: cover, blurred: blurred, palette: palette)
        arrangeStage.showTimes = true
        arrangeStage.elapsed = 74
        arrangeStage.duration = 215
        if writePNG(FullScreenStage(scene: arrangeStage, size: stillSize, edit: outlined), size: stillSize, to: folder.appendingPathComponent("fullscreen-opt-arrange-outline-stage.png")) {
            print("wrote fullscreen-opt-arrange-outline-stage.png")
        }

        // Frames for the README's demo: each look for three seconds, ten frames a second.
        let frames = folder.deletingLastPathComponent().appendingPathComponent("frames", isDirectory: true)
        try? FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        let frameSize = CGSize(width: 720, height: 405)
        let styles = FullScreenStyle.allCases
        let perStyle = 3.0
        let fps = 10.0
        let total = Int(perStyle * fps) * styles.count
        for n in 0..<total {
            let seconds = Double(n) / fps
            let segment = min(Int(seconds / perStyle), styles.count - 1)
            let local = seconds - Double(segment) * perStyle
            // Each look starts a little before a line change, so every one shows a glide.
            let position = 2.2 * Double(segment * 2) + 1.7 + local
            let scene = sampleScene(style: styles[segment], position: position, time: 30 + seconds * 3, cover: cover, blurred: blurred, palette: palette)
            let name = String(format: "frame-%04d.png", n)
            writePNG(FullScreenStage(scene: scene, size: frameSize), size: frameSize, to: frames.appendingPathComponent(name))
        }
        print("wrote \(total) demo frames to \(frames.path)")

        // The picture GitHub shows when the repository is shared.
        let card = CGSize(width: 1280, height: 640)
        writePNG(SocialPreview(), size: card, to: folder.appendingPathComponent("social-preview.png"))
        print("wrote social-preview.png")
    }
}

/// The 1280 by 640 picture for the repository's social preview: the app's mark and name on the
/// left, a crisp glimpse of the lyrics on the right. Drawn flat on a dark plate, in the app's own gold.
struct SocialPreview: View {
    private static let gold = Color(red: 0.85, green: 0.67, blue: 0.29)
    private static let cream = Color(red: 0.99, green: 0.95, blue: 0.87)
    private static let lines = [
        "Neon rivers on the avenue",
        "I count the lights till you call",
        "Every window hums a melody",
        "Hold the night a little longer",
        "We were never meant to sleep",
    ]

    var body: some View {
        let size = CGSize(width: 1280, height: 640)
        return ZStack {
            LinearGradient(
                colors: [Color(red: 0.125, green: 0.125, blue: 0.13), Color(red: 0.065, green: 0.065, blue: 0.07)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            HStack(alignment: .center, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    LMark()
                        .frame(width: 112, height: 150)
                    Text("LyricBar")
                        .font(.system(size: 92, weight: .semibold))
                        .tracking(-2)
                        .foregroundColor(Self.cream)
                        .padding(.top, 34)
                    Text("Synced lyrics for Spotify, Apple Music\nand YouTube, right on your Mac.")
                        .font(.system(size: 29, weight: .regular))
                        .foregroundColor(Color.white.opacity(0.58))
                        .lineSpacing(7)
                        .padding(.top, 14)
                }
                .frame(width: 540, alignment: .leading)
                Rectangle()
                    .fill(LinearGradient(colors: [Self.gold.opacity(0), Self.gold.opacity(0.55), Self.gold.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 2, height: 420)
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(Array(Self.lines.enumerated()), id: \.offset) { index, text in
                        line(text, index: index)
                    }
                }
                .padding(.leading, 56)
                Spacer(minLength: 0)
            }
            .padding(.leading, 80)
        }
        .frame(width: size.width, height: size.height)
    }

    /// The third line is the one being sung: lit up to about half way, the rest dimmer.
    private func line(_ text: String, index: Int) -> some View {
        let distance = abs(index - 2)
        let font = Font.system(size: 40, weight: .semibold)
        return ZStack(alignment: .leading) {
            Text(text).font(font).foregroundColor(Color.white.opacity(index == 2 ? 0.30 : max(0.30 - Double(distance) * 0.07, 0.12)))
            if index == 2 {
                Text(text).font(font).foregroundColor(Self.cream)
                    .mask(alignment: .leading) { Rectangle().frame(width: 226) }
            }
        }
        .fixedSize()
    }
}

/// The app's mark: an L whose foot is the line being sung, gold as far as it has been sung.
struct LMark: View {
    /// How far along the foot the gold goes, as a fraction of the width.
    var split: Double = 0.62
    /// The stroke's thickness as a fraction of the width.
    var thickness: Double = 0.2

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let t = w * thickness
            let r = t / 2
            let split = w * self.split
            let l = Path { p in
                p.move(to: CGPoint(x: r, y: r))
                p.addLine(to: CGPoint(x: r, y: h - r))
                p.addLine(to: CGPoint(x: w - r, y: h - r))
            }
            let stroke = StrokeStyle(lineWidth: t, lineCap: .round, lineJoin: .round)
            ZStack(alignment: .topLeading) {
                l.stroke(Color(white: 0.42), style: stroke)
                    .mask(alignment: .topLeading) { Rectangle().frame(width: w - split).offset(x: split) }
                l.stroke(
                    LinearGradient(colors: [Color(red: 0.99, green: 0.95, blue: 0.87), Color(red: 0.94, green: 0.83, blue: 0.60), Color(red: 0.85, green: 0.67, blue: 0.29)], startPoint: .top, endPoint: .bottom),
                    style: stroke
                )
                .mask(alignment: .topLeading) { Rectangle().frame(width: split) }
            }
        }
    }
}
