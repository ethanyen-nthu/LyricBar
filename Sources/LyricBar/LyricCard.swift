// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import SwiftUI
import AppKit
import LyricBarCore

/// A square picture of one lyric line, in the colours of the cover, for sharing.
struct LyricCardView: View {
    let line: String
    let title: String
    let artist: String
    let cover: NSImage?
    let colors: [PaletteColor]

    static let side: CGFloat = 1080

    /// Shorter lines are set bigger.
    private var fontSize: CGFloat {
        switch line.count {
        case ..<24: return 108
        case ..<48: return 86
        case ..<90: return 68
        default: return 54
        }
    }

    private func tone(_ index: Int, dim: Double) -> Color {
        let c = colors.isEmpty ? PaletteColor(hue: 0.07, saturation: 0.6, brightness: 0.8) : colors[min(index, colors.count - 1)]
        let k = 1 - dim
        return Color(red: c.red * k, green: c.green * k, blue: c.blue * k)
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [tone(0, dim: 0.55), tone(1, dim: 0.62), tone(2, dim: 0.7)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                Text(line)
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(.white)
                    .lineSpacing(6)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                HStack(spacing: 28) {
                    if let cover {
                        Image(nsImage: cover)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 104, height: 104)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title).font(.system(size: 38, weight: .semibold)).lineLimit(1)
                        Text(artist).font(.system(size: 32)).opacity(0.78).lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    Spacer(minLength: 0)
                    Text("LyricBar").font(.system(size: 28, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                }
            }
            .padding(96)
        }
        .frame(width: Self.side, height: Self.side)
    }
}

@MainActor
enum LyricCard {
    /// The card as a picture, 1080 by 1080 points, with colours taken from the cover (or from the
    /// song's name when there is no cover).
    static func render(line: String, title: String, artist: String, cover: NSImage?, seed: String) -> NSImage? {
        var colors = ArtworkPalette.fallback(seed: seed)
        if let cover, let rgba = FullScreenArtModel.pixels(of: cover, side: 32) {
            colors = ArtworkPalette.colors(rgba: rgba, width: 32, height: 32, count: 4)
        }
        let renderer = ImageRenderer(content: LyricCardView(line: line, title: title, artist: artist, cover: cover, colors: colors))
        renderer.scale = 1
        return renderer.nsImage
    }

    /// Puts the picture, and the line as text, on the clipboard.
    static func copy(_ image: NSImage, text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects([image])
        board.setString(text, forType: .string)
    }
}
