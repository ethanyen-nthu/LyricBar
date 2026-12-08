import AppKit
import CoreImage
import LyricBarCore
import SwiftUI

// MARK: - Choices

/// The four looks of the full-screen lyrics view.
enum FullScreenStyle: String, Codable, CaseIterable, Identifiable {
    case glow, poster, stage, abstract

    var id: String { rawValue }

    var title: String {
        switch self {
        case .glow: return tr("Colour glow")
        case .poster: return tr("Big type")
        case .stage: return tr("Cover stage")
        case .abstract: return tr("Abstract art")
        }
    }

    var detail: String {
        switch self {
        case .glow: return tr("Colours from the cover drift slowly behind centered lyrics.")
        case .poster: return tr("Huge lines on a dark screen, each word lighting up as it is sung.")
        case .stage: return tr("The cover on one side, lyrics on the other, over a soft haze of its colours.")
        case .abstract: return tr("Slow lines of light in the song's colours that swell when a new line starts.")
        }
    }

    var symbol: String {
        switch self {
        case .glow: return "sun.max"
        case .poster: return "textformat.size"
        case .stage: return "photo"
        case .abstract: return "waveform"
        }
    }

    /// The style after this one, wrapping around, for the arrow keys.
    func next(_ step: Int) -> FullScreenStyle {
        let all = FullScreenStyle.allCases
        let i = all.firstIndex(of: self) ?? 0
        return all[((i + step) % all.count + all.count) % all.count]
    }
}

// MARK: - What one frame shows

/// Everything one frame of the full-screen view needs, as plain values. The live window builds
/// one of these from the player on every tick; the screenshot runner builds them by hand to
/// draw the README's stills and demo frames. The same views draw both, so they can't drift apart.
struct FullScreenScene {
    var style = FullScreenStyle.glow
    var lively = false
    var reduceMotion = false
    var lines: [LyricLine] = []
    var activeIndex: Int?
    /// Where the lyric column is centred, as a line number. Nil: on the active line. Frames
    /// drawn without animation set it between two lines so the move is smooth.
    var center: Double?
    /// How much of the active line has been sung, 0 to 1.
    var fraction = 0.0
    /// Seconds since the active line began.
    var sinceLineStart = 10.0
    var placeholder: String?
    var title = ""
    var artist = ""
    /// How far through the song, 0 to 1.
    var progress = 0.0
    var artwork: NSImage?
    /// The cover, already blurred, for the cover stage's haze.
    var blurred: NSImage?
    var palette: [PaletteColor] = ArtworkPalette.fallback(seed: "lyricbar")
    var showInfo = true
    var showProgress = true
    var showClock = false
    var showTranslation = true
    var translations: [Int: String] = [:]
    /// The animation clock in seconds. Everything that moves is a function of this.
    var time = 0.0
    var now = Date()

    /// Palette colour `i`, wrapping around, optionally darker or see-through.
    func tint(_ i: Int, brightness: Double = 1, opacity: Double = 1) -> Color {
        guard !palette.isEmpty else { return Color.gray.opacity(opacity) }
        let c = palette[((i % palette.count) + palette.count) % palette.count].scaled(brightness: brightness)
        return Color(red: c.red, green: c.green, blue: c.blue).opacity(opacity)
    }

    /// A colour along the palette, 0 at the first colour and 1 at the last.
    func along(_ position: Double, opacity: Double = 1) -> Color {
        guard !palette.isEmpty else { return Color.gray.opacity(opacity) }
        let p = min(max(position, 0), 1) * Double(palette.count - 1)
        let i = min(Int(p), palette.count - 1)
        let j = min(i + 1, palette.count - 1)
        let c = palette[i].mixed(with: palette[j], amount: p - Double(i))
        return Color(red: c.red, green: c.green, blue: c.blue).opacity(opacity)
    }

    /// How fast backgrounds move: slow when calm, quicker when lively, nearly still with
    /// Reduce motion on.
    var drift: Double { reduceMotion ? 0.03 : (lively ? 0.24 : 0.07) }

    /// A swell right after a line changes that fades away. Only the lively mode has it.
    var pulse: Double { (reduceMotion || !lively) ? 0 : exp(-sinceLineStart * 2.4) }

    /// The line the column is centred on.
    var centerLine: Double { center ?? Double(activeIndex ?? -1) }
}

extension FullScreenScene {
    /// A frame for the settings page and the README: the demo text, a warm palette, the
    /// middle of a line.
    static func demo(style: FullScreenStyle, time: Double = 40) -> FullScreenScene {
        var scene = FullScreenScene()
        scene.style = style
        scene.lines = DemoLyrics.lines
        scene.activeIndex = 1
        scene.fraction = 0.5
        scene.sinceLineStart = 2
        scene.title = "Demo Song"
        scene.artist = "LyricBar"
        scene.progress = 0.3
        scene.palette = FullScreenScene.demoPalette
        scene.time = time
        return scene
    }

    static let demoPalette: [PaletteColor] = [
        PaletteColor(hue: 0.96, saturation: 0.68, brightness: 0.86),
        PaletteColor(hue: 0.07, saturation: 0.75, brightness: 0.95),
        PaletteColor(hue: 0.74, saturation: 0.55, brightness: 0.80),
        PaletteColor(hue: 0.55, saturation: 0.60, brightness: 0.85),
    ]
}

// MARK: - Cover colours and blur

/// Blends from one palette to the next when the song changes, instead of switching.
@MainActor
final class FullScreenPaletteModel {
    private var from = ArtworkPalette.fallback(seed: "lyricbar")
    private var to = ArtworkPalette.fallback(seed: "lyricbar")
    private var changedAt: TimeInterval = -100

    func set(_ palette: [PaletteColor], now: TimeInterval) {
        guard palette != to else { return }
        from = current(at: now)
        to = palette
        changedAt = now
    }

    func current(at now: TimeInterval) -> [PaletteColor] {
        let t = min(max((now - changedAt) / 1.6, 0), 1)
        if t >= 1 { return to }
        let eased = t * t * (3 - 2 * t)
        return zip(from, to).map { $0.mixed(with: $1, amount: eased) }
    }
}

/// The cover of the song on screen, with what is worked out from it once per song: its
/// colours and a blurred copy. Nothing here runs per frame.
@MainActor
final class FullScreenArtModel {
    private(set) var sharp: NSImage?
    private(set) var blurred: NSImage?
    let palette = FullScreenPaletteModel()

    func update(image: NSImage?, trackID: String?) {
        let now = ProcessInfo.processInfo.systemUptime
        sharp = image
        guard let image else {
            blurred = nil
            palette.set(ArtworkPalette.fallback(seed: trackID ?? "lyricbar"), now: now)
            return
        }
        blurred = Self.blurredCopy(of: image)
        if let rgba = Self.pixels(of: image, side: 32) {
            palette.set(ArtworkPalette.colors(rgba: rgba, width: 32, height: 32, count: 4), now: now)
        } else {
            palette.set(ArtworkPalette.fallback(seed: trackID ?? "lyricbar"), now: now)
        }
    }

    /// The picture shrunk to a `side` by `side` square of RGBA bytes.
    static func pixels(of image: NSImage, side: Int) -> [UInt8]? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? bytes : nil
    }

    /// A small, heavily blurred copy. Scaled up to fill a screen it is a soft haze of the
    /// cover's colours, and it is made once so no blur is computed while the screen runs.
    static func blurredCopy(of image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cg)
        let longest = max(input.extent.width, input.extent.height)
        guard longest > 0 else { return nil }
        let scale = 192 / longest
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(small.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(10, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: small.extent),
              let result = CIContext().createCGImage(output, from: small.extent) else { return nil }
        return NSImage(cgImage: result, size: NSSize(width: small.extent.width, height: small.extent.height))
    }
}

// MARK: - A column of lyric lines that keeps one line in the middle

private struct LineIndexKey: LayoutValueKey {
    static let defaultValue: Int = 0
}

extension View {
    /// Tells `LyricStackLayout` which line of the song this view is.
    func lyricIndex(_ index: Int) -> some View {
        layoutValue(key: LineIndexKey.self, value: index)
    }
}

/// Stacks lines of different heights and slides them so line number `center` sits in the
/// vertical middle. `center` is animatable, so moving from one line to the next is one smooth
/// glide however tall each line is.
struct LyricStackLayout: Layout {
    var center: Double
    var spacing: CGFloat
    var leading: Bool

    var animatableData: Double {
        get { center }
        set { center = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 600, height: proposal.height ?? 600)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        var heights: [CGFloat] = []
        var middles: [CGFloat] = []
        var numbers: [Double] = []
        var top: CGFloat = 0
        for subview in subviews {
            let height = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
            heights.append(height)
            middles.append(top + height / 2)
            numbers.append(Double(subview[LineIndexKey.self]))
            top += height + spacing
        }
        let focus = focusPoint(middles: middles, numbers: numbers)
        for (i, subview) in subviews.enumerated() {
            let y = bounds.midY + (middles[i] - focus)
            subview.place(
                at: CGPoint(x: leading ? bounds.minX : bounds.midX, y: y),
                anchor: leading ? .leading : .center,
                proposal: ProposedViewSize(width: bounds.width, height: heights[i])
            )
        }
    }

    /// The point in the stack that `center` falls on, found between the two lines around it.
    private func focusPoint(middles: [CGFloat], numbers: [Double]) -> CGFloat {
        guard let first = numbers.first, let last = numbers.last else { return 0 }
        if center <= first { return middles[0] }
        if center >= last { return middles[middles.count - 1] }
        for i in 0..<(numbers.count - 1) where center >= numbers[i] && center <= numbers[i + 1] {
            let span = numbers[i + 1] - numbers[i]
            let t = span > 0 ? (center - numbers[i]) / span : 0
            return middles[i] + (middles[i + 1] - middles[i]) * CGFloat(t)
        }
        return middles[0]
    }
}
