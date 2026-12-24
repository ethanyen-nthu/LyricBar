// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

/// Behind-window blur for the floating lyrics. The blur ignores SwiftUI
/// clipping, so rounded corners are applied through the view's own mask image.
struct VisualEffectView: NSViewRepresentable {
    var cornerRadius: CGFloat
    var light: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.material = .hudWindow
        configure(view)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        configure(view)
    }

    private func configure(_ view: NSVisualEffectView) {
        view.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        view.maskImage = Self.maskImage(cornerRadius: cornerRadius)
    }

    private static func maskImage(cornerRadius: CGFloat) -> NSImage {
        let radius = max(cornerRadius, 1)
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Where each visible lyric line is drawn, in the canvas's own coordinates (origin at the top
/// left), so a click on the floating window can be matched to a line.
struct LineFramesKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The latest line positions, read by the window when the mouse is clicked. It is a plain
/// object, not view state, so keeping it up to date never redraws anything.
final class LineHitMap {
    var frames: [Int: CGRect] = [:]

    /// The line under a point, allowing a little room above and below each line.
    func line(at point: CGPoint) -> Int? {
        frames.first { $0.value.insetBy(dx: 0, dy: -4).contains(point) }?.key
    }
}

/// Draws the lyrics exactly as the floating window shows them. Used by the real
/// window and by the live preview in Settings, so the two can't drift apart.
struct LyricsCanvas: View {
    let prefs: Preferences
    /// The size to draw at. The real window passes its own size, so it can be
    /// resized by dragging; the preview passes the size from the settings.
    let size: CGSize
    let lines: [LyricLine]
    let activeIndex: Int?
    let placeholder: String?
    let header: String?
    let artwork: NSImage?
    let toast: String?
    /// Translated lines by line number; empty when translation is off.
    var translations: [Int: String] = [:]
    /// True while the music plays on its own after the active line: the line gives way to a ♪.
    var inNote = false
    /// The real window uses behind-window blur; the in-app preview can't, so it
    /// swaps in a SwiftUI material.
    var systemBlur = true
    /// How far the current line has been sung, to light up its words one by one; nil draws it whole.
    var progress: TopBarProgress?

    static let spaceName = "lyricsCanvas"

    var body: some View {
        let p = prefs
        ZStack {
            background(p)

            HStack(spacing: 16) {
                if p.showAlbumArt, p.albumArtSide == .left, let artwork { albumArt(artwork, p) }
                lyricsColumn(p)
                if p.showAlbumArt, p.albumArtSide == .right, let artwork { albumArt(artwork, p) }
            }
            .padding(p.padding)
            // A tight shadow for crisp edges and a wide one for lift, instead of one muddy blur.
            .shadow(color: .black.opacity(p.textShadow ? 0.38 : 0), radius: p.textShadow ? 1.2 : 0, x: 0, y: 0.5)
            .shadow(color: .black.opacity(p.textShadow ? 0.34 : 0), radius: p.textShadow ? 9 : 0, x: 0, y: 2)

            if let toast {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(.ultraThinMaterial))
                    .background(Capsule().fill(Color.black.opacity(0.45)))
                    .overlay(Capsule().strokeBorder(UI.edge, lineWidth: 1))
                    .environment(\.colorScheme, .dark)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(10)
                    .transition(.opacity.combined(with: .offset(y: 4)))
            }
        }
        .animation(.lbOut(0.2), value: toast != nil)
        .frame(width: size.width, height: size.height)
    }

    private func albumArt(_ artwork: NSImage, _ p: Preferences) -> some View {
        Image(nsImage: artwork)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: artSize(p), height: artSize(p))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
    }

    private func artSize(_ p: Preferences) -> CGFloat {
        min(max(size.height - p.padding * 2, 40), 112)
    }

    // MARK: Background

    @ViewBuilder
    private func background(_ p: Preferences) -> some View {
        if p.showBackground {
            let light = p.backgroundColor.luminance > 0.6
            let shape = RoundedRectangle(cornerRadius: p.cornerRadius, style: .continuous)
            ZStack {
                if p.blurBackground {
                    if systemBlur {
                        VisualEffectView(cornerRadius: p.cornerRadius, light: light)
                    } else {
                        shape.fill(.ultraThinMaterial)
                            .environment(\.colorScheme, light ? .light : .dark)
                    }
                }
                p.backgroundColor.color.opacity(p.backgroundOpacity)
                // Light from above: a faint sheen across the top that is gone by mid-height.
                LinearGradient(
                    colors: [Color.white.opacity(light ? 0.28 : 0.07), Color.white.opacity(0)],
                    startPoint: .top,
                    endPoint: UnitPoint(x: 0.5, y: 0.6)
                )
            }
            .clipShape(shape)
            .overlay {
                if p.showBorder {
                    // Brighter along the top edge, like light catching glass.
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [p.borderColor.color, p.borderColor.color.opacity(0.35)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                }
            }
        }
    }

    // MARK: Lines

    private func lyricsColumn(_ p: Preferences) -> some View {
        VStack(alignment: p.textAlign.horizontal, spacing: p.lineSpacing) {
            if let header {
                Text(header)
                    .font(makeFont(p, size: max(11, p.fontSize * 0.42), weight: .medium))
                    .foregroundStyle(p.inactiveColor.color)
                    .lineLimit(1)
            }
            if let placeholder {
                Text(placeholder)
                    .font(makeFont(p, size: p.fontSize * 0.8))
                    .foregroundStyle(p.activeColor.color.opacity(0.78))
                    .multilineTextAlignment(p.textAlign.textAlignment)
                    .lineLimit(2)
                    .minimumScaleFactor(0.55)
                    .transition(.opacity)
            } else {
                ForEach(visibleIndices(p), id: \.self) { index in
                    lineView(index, p)
                        // The next line rises into place as the others shift up.
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: p.textAlign.alignment)
        .animation(.lbReduced(.easeInOut(duration: 0.32)), value: activeIndex)
        .animation(.lbOut(0.22), value: placeholder)
        .mask {
            if p.edgeFade {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.12),
                        .init(color: .black, location: 0.88),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                Rectangle()
            }
        }
    }

    private func visibleIndices(_ p: Preferences) -> [Int] {
        let count = lines.count
        guard count > 0 else { return [] }
        let active = activeIndex ?? -1
        let lower = max(0, active - p.linesBefore)
        let upper = min(count - 1, active + p.linesAfter)
        guard lower <= upper else { return [] }
        return Array(lower...upper)
    }

    @ViewBuilder
    private func lineView(_ index: Int, _ p: Preferences) -> some View {
        if lines.indices.contains(index) {
            let line = lines[index]
            let current = activeIndex ?? -1
            let isActive = index == current
            let distance = abs(index - current)
            let size = isActive ? p.fontSize : p.fontSize * p.inactiveScale
            let isNote = isActive && inNote
            let shown = isNote ? "♪" : (line.text.isEmpty ? (p.showNoteForGaps ? "♪" : " ") : line.text)

            VStack(alignment: p.textAlign.horizontal, spacing: 3) {
                if isActive, !isNote, !line.text.isEmpty, let progress {
                    SungWords(text: shown, progress: progress, color: p.activeColor.color)
                        .font(makeFont(p, size: size))
                        .tracking(size >= 24 ? -size * 0.01 : 0)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                } else {
                    Text(shown)
                        .font(makeFont(p, size: size))
                        .tracking(isActive && size >= 24 ? -size * 0.01 : 0)
                        .foregroundStyle(isActive ? p.activeColor.color : p.inactiveColor.color)
                        .lineLimit(isActive ? 2 : 1)
                        .minimumScaleFactor(0.7)
                }
                if p.showRomanization, !isNote, let romanized = Romanizer.romanize(line.text) {
                    Text(romanized)
                        .font(makeFont(p, size: size * 0.58, weight: .regular))
                        .foregroundStyle(isActive ? p.activeColor.color.opacity(0.78) : p.inactiveColor.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                if !isNote, let translated = translations[index], !translated.isEmpty {
                    Text(translated)
                        .font(makeFont(p, size: size * 0.62, weight: .regular))
                        .foregroundStyle(isActive ? p.activeColor.color.opacity(0.85) : p.inactiveColor.color)
                        .lineLimit(isActive ? 2 : 1)
                        .minimumScaleFactor(0.7)
                }
            }
            .multilineTextAlignment(p.textAlign.textAlignment)
            .frame(maxWidth: .infinity, alignment: p.textAlign.alignment)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: LineFramesKey.self, value: [index: proxy.frame(in: .named(Self.spaceName))])
                }
            )
            .opacity(isActive ? 1 : max(0.45, 1 - 0.2 * Double(max(distance - 1, 0))))
            // Lines further from the one being sung soften a little, which pulls the eye to it.
            .blur(radius: min(Double(max(distance - 1, 0)) * 0.55, 1.2))
        }
    }

    private func makeFont(_ p: Preferences, size: CGFloat, weight: FontWeightChoice? = nil) -> Font {
        let w = (weight ?? p.fontWeight).weight
        if p.fontFamily == "System" {
            return .system(size: size, weight: w, design: p.fontDesign.design)
        }
        return Font.custom(p.fontFamily, size: size).weight(w)
    }
}

/// A line whose words brighten one after another as they are sung.
private struct SungWords: View {
    let text: String
    let progress: TopBarProgress
    let color: Color

    var body: some View {
        // Twenty-four times a second is as smooth as a fade of one word needs, and nothing is drawn while paused.
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !progress.isPlaying)) { _ in
            let tokens = LineProgress.tokens(text)
            let sung = LineProgress.tokenProgress(tokens: tokens, fraction: progress.fraction())
            zip(tokens, sung).reduce(Text("")) { line, word in
                line + Text(word.0).foregroundColor(color.opacity(0.42 + 0.58 * word.1))
            }
        }
    }
}

/// The real floating window's content.
struct OverlayView: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore
    /// Kept up to date with where the lines are, for click-to-seek.
    var hitMap: LineHitMap?

    var body: some View {
        GeometryReader { geo in
            LyricsCanvas(
                prefs: store.prefs,
                size: geo.size,
                lines: controller.lines,
                activeIndex: controller.currentIndex,
                placeholder: controller.placeholder,
                header: header,
                artwork: controller.artwork,
                toast: controller.toast,
                translations: store.prefs.translateLyrics && store.prefs.translationInOverlay ? controller.translations : [:],
                inNote: controller.inWorkedOutNote,
                progress: store.prefs.overlayWordByWord ? controller.topBarProgress() : nil
            )
            .coordinateSpace(name: LyricsCanvas.spaceName)
            .onPreferenceChange(LineFramesKey.self) { hitMap?.frames = $0 }
            // For VoiceOver the window is one element whose value is the line being sung.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("Lyrics"))
            .accessibilityValue(spokenLine)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private var spokenLine: String {
        if let placeholder = controller.placeholder { return placeholder }
        if controller.inWorkedOutNote { return tr("Instrumental") }
        guard let index = controller.currentIndex, controller.lines.indices.contains(index) else { return "" }
        var spoken = controller.lines[index].text
        if store.prefs.translateLyrics, store.prefs.translationInOverlay, let translated = controller.translations[index] {
            spoken += ". " + translated
        }
        return spoken
    }

    private var header: String? {
        guard store.prefs.showTrackHeader, let snap = controller.snapshot else { return nil }
        return snap.artist.isEmpty ? snap.title : "\(snap.title) — \(snap.artist)"
    }
}
