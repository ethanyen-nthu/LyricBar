// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

/// What the top bar looks like: a strip across the whole screen, or an island as wide as the words.
enum TopBarStyle: String, Codable, CaseIterable {
    case strip, island
}

/// One text on the island. It keeps its number while it goes from "next" to "now", so it is seen to move there.
struct IslandPiece: Identifiable, Equatable {
    /// Right of the camera, left of it, or gone.
    enum Place { case next, now, gone }
    var id: Int
    var text: String
    var place: Place
    /// The song's name and artist, when there is no line to show.
    var isTitle = false
}

/// Time until the next line, while the music plays on its own.
struct IslandWait {
    var isPlaying: Bool
    /// 1 when the break begins, 0 when the line starts.
    var left: () -> Double
}

/// The lyrics around the camera: the line being sung on the left of it, the next one on the right. When its turn comes the next
/// line goes behind the camera and comes out on the left. No taller than the menu bar and no wider than its words.
struct IslandBar: View {
    let p: Preferences
    let pieces: [IslandPiece]
    let metrics: TopBarMetrics
    var cover: NSImage?
    var progress: TopBarProgress?
    var wait: IslandWait?

    private static let margin: CGFloat = 14, coverSide: CGFloat = 20

    private struct Layout {
        var size: CGFloat, left: CGFloat, right: CGFloat, leftRoom: CGFloat
        var shape: IslandShape
    }

    private var layout: Layout {
        let size = CGFloat(p.topBarFontSize)
        let gap = metrics.hasNotch ? metrics.gap : 28
        // Where the camera is; without one, the middle.
        let middle = metrics.hasNotch ? metrics.leftWidth + metrics.gap / 2 : metrics.leftWidth
        let leftRoom = max(60, (middle - gap / 2) * 0.72), rightRoom = max(0, min(leftRoom, metrics.rightRoom))
        let left = width(pieces.first { $0.place == .now }, size, leftRoom)
        let right = rightRoom < 90 ? 0 : width(pieces.first { $0.place == .next }, size, rightRoom)
        let shape = IslandShape(left: left + Self.margin * 2, right: right > 0 ? right + Self.margin * 2 : Self.margin, gap: gap, middle: middle)
        return Layout(size: size, left: left, right: right, leftRoom: leftRoom, shape: shape)
    }

    /// Where it is, for whoever has to stay out of its way.
    var shape: IslandShape { layout.shape }

    var body: some View {
        let l = layout, size = l.size, left = l.left, right = l.right, leftRoom = l.leftRoom, shape = l.shape
        let gap = shape.gap, middle = shape.middle

        ZStack(alignment: .topLeading) {
            shape.fill(p.topBarBackgroundColor.color)
            if let wait { IslandEdge(shape: shape, color: p.topBarTextColor.color, wait: wait) }
            ForEach(pieces) { piece in
                let own = piece.place == .next ? right : piece.place == .now ? left : width(piece, size, leftRoom)
                line(piece, size: size)
                    .frame(width: max(own, 1), height: metrics.height, alignment: .leading)
                    .opacity(piece.place == .gone || (piece.place == .next && right == 0) ? 0 : 1)
                    .offset(x: x(of: piece.place, width: own, middle: middle, gap: gap))
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .animation(.lbReduced(.spring(response: 0.5, dampingFraction: 0.92)), value: pieces)
    }

    private func x(of place: IslandPiece.Place, width: CGFloat, middle: CGFloat, gap: CGFloat) -> CGFloat {
        switch place {
        case .next: return middle + gap / 2 + Self.margin
        case .now: return middle - gap / 2 - Self.margin - width
        case .gone: return middle - gap / 2 - Self.margin - width - 40
        }
    }

    @ViewBuilder
    private func line(_ piece: IslandPiece, size: CGFloat) -> some View {
        HStack(spacing: 8) {
            if piece.isTitle, piece.place == .now, let cover {
                Image(nsImage: cover)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.coverSide, height: Self.coverSide)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            Group {
                if piece.place == .now, !piece.isTitle, p.topBarWordMode != .off, let progress {
                    TopBarWords(text: piece.text, color: p.topBarTextColor.color, mode: p.topBarWordMode, progress: progress, label: "island")
                } else {
                    Text(piece.text).foregroundStyle(piece.place == .next ? p.topBarNextColor.color : p.topBarTextColor.color)
                }
            }
            .font(Font(font(size)))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
    }

    /// How wide a text is drawn: the island is cut to it, so it has to be known before.
    private func width(_ piece: IslandPiece?, _ size: CGFloat, _ room: CGFloat) -> CGFloat {
        guard let piece, !piece.text.isEmpty else { return 0 }
        let text = (piece.text as NSString).size(withAttributes: [.font: font(size)]).width.rounded(.up) + 2
        let extra = piece.isTitle && piece.place == .now && cover != nil ? Self.coverSide + 8 : 0
        return min(text + extra, room)
    }

    private func font(_ size: CGFloat) -> NSFont {
        let own = p.topBarOwnFont
        let family = own ? p.topBarFontFamily : p.fontFamily, design = own ? p.topBarFontDesign : p.fontDesign
        let weight = (own ? p.topBarFontWeight : p.fontWeight).nsWeight
        guard family != "System" else {
            let plain = NSFont.systemFont(ofSize: size, weight: weight)
            return plain.fontDescriptor.withDesign(design.nsDesign).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
        }
        let described = NSFontDescriptor(fontAttributes: [.family: family, .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue]])
        return NSFont(descriptor: described, size: size) ?? .systemFont(ofSize: size, weight: weight)
    }
}

/// Black that grows out of the camera notch: soft corners below, and above a small curve into the edge of the screen.
struct IslandShape: Shape {
    var left: CGFloat
    var right: CGFloat
    var gap: CGFloat
    var middle: CGFloat
    /// Only the line around it, for the light.
    var isOpen = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(left, right) }
        set { (left, right) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let from = middle - gap / 2 - left, to = middle + gap / 2 + right, h = rect.height
        let flare: CGFloat = 7, r = min(13, h / 2.3)
        var path = Path()
        path.move(to: CGPoint(x: from - flare, y: 0))
        path.addQuadCurve(to: CGPoint(x: from, y: flare), control: CGPoint(x: from, y: 0))
        path.addLine(to: CGPoint(x: from, y: h - r))
        path.addQuadCurve(to: CGPoint(x: from + r, y: h), control: CGPoint(x: from, y: h))
        path.addLine(to: CGPoint(x: to - r, y: h))
        path.addQuadCurve(to: CGPoint(x: to, y: h - r), control: CGPoint(x: to, y: h))
        path.addLine(to: CGPoint(x: to, y: flare))
        path.addQuadCurve(to: CGPoint(x: to + flare, y: 0), control: CGPoint(x: to, y: 0))
        if !isOpen { path.closeSubpath() }
        return path
    }
}

/// A thin light along the edge that runs down to the middle until the next line starts.
private struct IslandEdge: View {
    var shape: IslandShape
    var color: Color
    var wait: IslandWait
    @State private var left = 0.0
    @State private var ticker = Timer.publish(every: 0.1, tolerance: 0.02, on: .main, in: .common).autoconnect()

    var body: some View {
        var edge = shape
        edge.isOpen = true
        return edge
            .trim(from: (1 - left) / 2, to: (1 + left) / 2)
            .stroke(color.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            .clipShape(shape)
            .onAppear { left = wait.left() }
            .onReceive(ticker) { _ in
                guard wait.isPlaying else { return }
                withAnimation(.linear(duration: 0.1)) { left = wait.left() }
            }
    }
}
