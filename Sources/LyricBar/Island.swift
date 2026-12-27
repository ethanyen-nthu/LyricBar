// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

/// What the top bar looks like: a strip across the whole screen, or an island as wide as the words.
enum TopBarStyle: String, Codable, CaseIterable {
    case strip, island
}

/// One text on the island. The lines take turns, left, right, left, right, and each stays where it is while it is sung; or the one
/// being sung is always on the left.
struct IslandPiece: Equatable {
    var id: Int
    var text: String
    /// Left of the camera, or right of it.
    var isLeft: Bool
    /// Being sung now, or waiting for its turn.
    var isNow: Bool
    /// The song's name and artist, when there is no line to show.
    var isTitle = false
    /// The same line of the same song, on the same side.
    var key: String { "\(id) \(isLeft) \(text)" }

    /// The line being sung and the next one somebody sings, which is there during a break too. `now` is -1 before the first
    /// line, when the title has the left side.
    static func around(_ now: Int, texts: [String], isNote: (Int) -> Bool, title: IslandPiece, takesTurns: Bool) -> [IslandPiece] {
        let before = texts.indices.prefix(max(now, 0)).reduce(0) { $0 + (isNote($1) ? 0 : 1) }
        let isSung = texts.indices.contains(now) && !isNote(now)
        // The first line is on the right, the second on the left. A break has the side of the line before it.
        let isLeft = !takesTurns || (before % 2 == 1) == isSung
        var pieces = [texts.indices.contains(now) ? IslandPiece(id: now, text: texts[now], isLeft: isLeft, isNow: true) : title]
        if let next = texts.indices.first(where: { $0 > now && !isNote($0) }) {
            pieces.append(IslandPiece(id: next, text: texts[next], isLeft: !isLeft, isNow: false))
        }
        return pieces
    }
}

/// Time until the next line, while the music plays on its own.
struct IslandWait {
    var isPlaying: Bool
    /// 1 when the break begins, 0 when the line starts.
    var left: () -> Double
}

/// The lyrics around the camera: the line being sung on one side of it and the next one on the other. No taller than the menu bar,
/// and as wide as the longest line, so that neither its outline nor its letters change during a song.
struct IslandBar: View {
    let p: Preferences
    let pieces: [IslandPiece]
    let metrics: TopBarMetrics
    /// The song's longest line, which decides the size of the letters and of the island.
    var longest = ""
    var cover: NSImage?
    var progress: TopBarProgress?
    var wait: IslandWait?

    private static let margin: CGFloat = 14, coverSide: CGFloat = 20

    private struct Layout {
        var size: CGFloat, left: CGFloat, right: CGFloat
        var shape: IslandShape
    }

    private var layout: Layout {
        let gap = metrics.hasNotch ? metrics.gap : 28
        // Where the camera is; without one, the middle.
        let middle = metrics.hasNotch ? metrics.leftWidth + metrics.gap / 2 : metrics.leftWidth
        let room = max(60, middle - gap / 2 - Self.margin * 2 - 12)
        var size = CGFloat(p.topBarFontSize)
        let need = textWidth(longest, size)
        if need > room { size = max(size * 0.8, (size * room / need * 2).rounded(.down) / 2) }
        var left = width(pieces.first { $0.isLeft }, size, room), right = width(pieces.first { !$0.isLeft }, size, room)
        if !longest.isEmpty {
            left = max(left, right, min(textWidth(longest, size), room))
            right = left
        }
        func side(_ words: CGFloat) -> CGFloat { words > 0 ? words + Self.margin * 2 : Self.margin }
        return Layout(size: size, left: left, right: right, shape: IslandShape(left: side(left), right: side(right), gap: gap, middle: middle))
    }

    /// Where it is, for whoever has to stay out of its way.
    var shape: IslandShape { layout.shape }

    var body: some View {
        let l = layout, shape = l.shape
        let fromLeft = shape.middle - shape.gap / 2 - Self.margin - l.left, fromRight = shape.middle + shape.gap / 2 + Self.margin

        ZStack(alignment: .topLeading) {
            shape.fill(p.topBarBackgroundColor.color)
            if let wait { IslandEdge(shape: shape, color: p.topBarTextColor.color, wait: wait) }
            ForEach(pieces, id: \.key) { piece in
                line(piece, size: l.size)
                    .frame(width: max(piece.isLeft ? l.left : l.right, 1), height: metrics.height, alignment: piece.isLeft ? .trailing : .leading)
                    .offset(x: piece.isLeft ? fromLeft : fromRight)
                    // The old line is gone before the new one comes, so they are never on top of each other.
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.25).delay(0.15)),
                                            removal: .opacity.animation(.easeOut(duration: 0.12))))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .animation(.lbReduced(.spring(response: 0.45, dampingFraction: 1)), value: pieces)
    }

    @ViewBuilder
    private func line(_ piece: IslandPiece, size: CGFloat) -> some View {
        HStack(spacing: 8) {
            if piece.isTitle, piece.isNow, let cover {
                Image(nsImage: cover)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.coverSide, height: Self.coverSide)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            Group {
                if piece.isNow, !piece.isTitle, p.topBarWordMode != .off, let progress {
                    TopBarWords(text: piece.text, color: p.topBarTextColor.color, mode: p.topBarWordMode, progress: progress, label: "island")
                } else {
                    Text(piece.text).foregroundStyle(piece.isNow ? p.topBarTextColor.color : p.topBarNextColor.color)
                }
            }
            .font(Font(font(size)))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
    }

    /// How wide a text is drawn: the island is cut to it, so it has to be known before.
    private func width(_ piece: IslandPiece?, _ size: CGFloat, _ room: CGFloat) -> CGFloat {
        guard let piece, !piece.text.isEmpty else { return 0 }
        let extra = piece.isTitle && piece.isNow && cover != nil ? Self.coverSide + 8 : 0
        return min(textWidth(piece.text, size) + extra, room)
    }

    private func textWidth(_ text: String, _ size: CGFloat) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font(size)]).width.rounded(.up) + 2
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
