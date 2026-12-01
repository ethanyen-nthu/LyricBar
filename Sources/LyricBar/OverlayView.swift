import AppKit
import LyricBarCore
import SwiftUI

/// Blurred backdrop for the overlay. Behind-window blur ignores SwiftUI clipping,
/// so the rounded corners are applied through the view's own mask image.
struct VisualEffectView: NSViewRepresentable {
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.material = .hudWindow
        view.maskImage = Self.maskImage(cornerRadius: cornerRadius)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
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

struct OverlayView: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore

    var body: some View {
        let p = store.prefs
        ZStack {
            background(p)

            HStack(spacing: 14) {
                if p.showAlbumArt, let art = controller.artwork {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: artSize(p), height: artSize(p))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                }
                lyricsColumn(p)
            }
            .padding(p.padding)
            .shadow(color: .black.opacity(p.textShadow ? 0.55 : 0), radius: p.textShadow ? 4 : 0, x: 0, y: 1)

            if let toast = controller.toast {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.65), in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(8)
            }
        }
        .frame(width: p.overlayWidth, height: p.overlayHeight)
    }

    private func artSize(_ p: Preferences) -> CGFloat {
        min(max(p.overlayHeight - p.padding * 2, 40), 110)
    }

    @ViewBuilder
    private func background(_ p: Preferences) -> some View {
        if p.showBackground {
            ZStack {
                if p.blurBackground {
                    VisualEffectView(cornerRadius: p.cornerRadius)
                }
                p.backgroundColor.color.opacity(p.backgroundOpacity)
            }
            .clipShape(RoundedRectangle(cornerRadius: p.cornerRadius, style: .continuous))
        }
    }

    private func lyricsColumn(_ p: Preferences) -> some View {
        VStack(alignment: p.textAlign.horizontal, spacing: p.lineSpacing) {
            if p.showTrackHeader, let snap = controller.snapshot {
                Text(snap.artist.isEmpty ? snap.title : "\(snap.title) — \(snap.artist)")
                    .font(makeFont(p, size: max(11, p.fontSize * 0.45)))
                    .foregroundStyle(p.inactiveColor.color)
                    .lineLimit(1)
            }
            if let placeholder = controller.placeholder {
                Text(placeholder)
                    .font(makeFont(p, size: p.fontSize * 0.8))
                    .foregroundStyle(p.inactiveColor.color)
                    .lineLimit(1)
            } else {
                ForEach(visibleIndices(p), id: \.self) { index in
                    lineView(index, p)
                        .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: p.textAlign.alignment)
        .animation(.easeInOut(duration: 0.3), value: controller.currentIndex)
    }

    private func visibleIndices(_ p: Preferences) -> [Int] {
        let count = controller.lines.count
        guard count > 0 else { return [] }
        let active = controller.currentIndex ?? -1
        let lower = max(0, active - p.linesBefore)
        let upper = min(count - 1, active + p.linesAfter)
        guard lower <= upper else { return [] }
        return Array(lower...upper)
    }

    @ViewBuilder
    private func lineView(_ index: Int, _ p: Preferences) -> some View {
        if controller.lines.indices.contains(index) {
            let line = controller.lines[index]
            let active = index == (controller.currentIndex ?? -1)
            let distance = abs(index - (controller.currentIndex ?? -1))
            let size = active ? p.fontSize : p.fontSize * p.inactiveScale
            let shown = line.text.isEmpty ? (p.showNoteForGaps ? "♪" : " ") : line.text

            VStack(alignment: p.textAlign.horizontal, spacing: 2) {
                Text(shown)
                    .font(makeFont(p, size: size))
                    .foregroundStyle(active ? p.activeColor.color : p.inactiveColor.color)
                    .lineLimit(active ? 2 : 1)
                    .minimumScaleFactor(0.7)
                if p.showRomanization, let romanized = Romanizer.romanize(line.text) {
                    Text(romanized)
                        .font(makeFont(p, size: size * 0.6))
                        .foregroundStyle(active ? p.activeColor.color.opacity(0.8) : p.inactiveColor.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .multilineTextAlignment(p.textAlign.textAlignment)
            .frame(maxWidth: .infinity, alignment: p.textAlign.alignment)
            .opacity(active ? 1 : max(0.4, 1 - 0.2 * Double(max(distance - 1, 0))))
        }
    }

    private func makeFont(_ p: Preferences, size: CGFloat) -> Font {
        if p.fontFamily == "System" {
            return .system(size: size, weight: p.fontWeight.weight)
        }
        return Font.custom(p.fontFamily, size: size).weight(p.fontWeight.weight)
    }
}
