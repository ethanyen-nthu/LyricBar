import AppKit
import LyricBarCore
import SwiftUI

// MARK: - The stage

/// One frame of the full-screen lyrics, drawn at `size`. It has no state of its own: give it
/// a scene and it draws that moment. Used by the live window and by the screenshot runner.
struct FullScreenStage: View {
    let scene: FullScreenScene
    let size: CGSize

    private var unit: CGFloat { min(size.width, size.height) }

    var body: some View {
        // Every layer is pinned to exactly the frame's size. A background that is drawn larger
        // than the frame (the cover haze is) would otherwise stretch the stack, and the title
        // and progress bar would be laid out past the edge of the picture.
        ZStack {
            background
                .frame(width: size.width, height: size.height)
                .clipped()
            lyrics
                .frame(width: size.width, height: size.height)
                .mask(edgeFade)
            extras
                .frame(width: size.width, height: size.height)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    /// Lines fade out before they reach the top and bottom edges, so they never run into the
    /// song title or the progress bar.
    private var edgeFade: some View {
        LinearGradient(
            stops: [
                .init(color: Color.black.opacity(0), location: 0),
                .init(color: Color.black, location: 0.10),
                .init(color: Color.black, location: 0.78),
                .init(color: Color.black.opacity(0), location: 0.90),
            ],
            startPoint: .top, endPoint: .bottom
        )
    }

    // MARK: Background

    @ViewBuilder
    private var background: some View {
        switch scene.style {
        case .glow: GlowBackground(scene: scene, size: size)
        case .poster: PosterBackground(scene: scene, size: size)
        case .stage: StageBackground(scene: scene, size: size)
        case .abstract: AbstractBackground(scene: scene, size: size)
        }
    }

    // MARK: Lyrics

    @ViewBuilder
    private var lyrics: some View {
        if scene.lines.isEmpty {
            placeholder
        } else {
            switch scene.style {
            case .glow:
                LyricColumn(
                    scene: scene, width: size.width * 0.80, height: size.height,
                    fontSize: unit * 0.085, weight: .bold, leading: false, spacing: unit * 0.04, glow: true
                )
            case .poster:
                LyricColumn(
                    scene: scene, width: size.width * 0.84, height: size.height,
                    fontSize: unit * 0.13, weight: .heavy, leading: true, spacing: unit * 0.055, glow: false
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, size.width * 0.085)
            case .stage:
                HStack(spacing: size.width * 0.06) {
                    cover
                    LyricColumn(
                        scene: scene, width: size.width * 0.44, height: size.height,
                        fontSize: unit * 0.068, weight: .semibold, leading: true, spacing: unit * 0.035, glow: false
                    )
                }
            case .abstract:
                LyricColumn(
                    scene: scene, width: size.width * 0.74, height: size.height,
                    fontSize: unit * 0.078, weight: .semibold, leading: false, spacing: unit * 0.04, glow: true
                )
            }
        }
    }

    private var placeholder: some View {
        Text(scene.placeholder ?? "")
            .font(.system(size: unit * 0.05, weight: .medium))
            .foregroundColor(Color.white.opacity(0.72))
            .multilineTextAlignment(.center)
            .frame(width: size.width * 0.7)
    }

    /// The cover on the cover stage: the real picture, or a tile in the song's colours.
    private var cover: some View {
        let side = min(size.height * 0.56, size.width * 0.34)
        let radius = unit * 0.022
        let tilt = scene.reduceMotion ? 0 : sin(scene.time * scene.drift * 4) * (scene.lively ? 4.0 : 1.6)
        return ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [scene.tint(0), scene.tint(2, brightness: 0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
            if let art = scene.artwork {
                Image(nsImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: side, height: side)
                    .clipped()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: side * 0.34, weight: .light))
                    .foregroundColor(Color.white.opacity(0.75))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.5), radius: unit * 0.04, y: unit * 0.02)
        .shadow(color: scene.tint(0, opacity: 0.4), radius: unit * 0.09)
        .rotation3DEffect(.degrees(tilt), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        .accessibilityHidden(true)
    }

    // MARK: Song, clock and progress

    private var extras: some View {
        let shift = scene.reduceMotion ? 0 : unit * 0.006 * sin(scene.time * 0.011)
        return ZStack {
            ZStack {
                if scene.showInfo, !scene.title.isEmpty {
                    VStack(alignment: .leading, spacing: unit * 0.006) {
                        Text(scene.title)
                            .font(.system(size: unit * 0.024, weight: .semibold))
                            .foregroundColor(Color.white.opacity(0.92))
                            .lineLimit(1)
                        if !scene.artist.isEmpty {
                            Text(scene.artist)
                                .font(.system(size: unit * 0.019, weight: .regular))
                                .foregroundColor(Color.white.opacity(0.62))
                                .lineLimit(1)
                        }
                    }
                    .shadow(color: Color.black.opacity(0.5), radius: 4)
                    .frame(maxWidth: size.width * 0.5, alignment: .leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(unit * 0.05)
                }
                if scene.showClock {
                    Text(scene.now.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: unit * 0.026, weight: .medium))
                        .monospacedDigit()
                        .foregroundColor(Color.white.opacity(0.7))
                        .shadow(color: Color.black.opacity(0.5), radius: 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(unit * 0.05)
                }
            }
            .offset(x: shift, y: shift)

            if scene.showProgress {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.white.opacity(0.12))
                        Rectangle()
                            .fill(Color.white.opacity(0.72))
                            .frame(width: size.width * CGFloat(min(max(scene.progress, 0), 1)))
                    }
                    .frame(height: max(2, unit * 0.004))
                }
            }
        }
    }
}

// MARK: - The column of lines

/// The lines around the current one, with the current one in the middle of the column.
struct LyricColumn: View {
    let scene: FullScreenScene
    let width: CGFloat
    let height: CGFloat
    let fontSize: CGFloat
    let weight: Font.Weight
    let leading: Bool
    let spacing: CGFloat
    var glow = false

    var body: some View {
        let center = scene.centerLine
        let focus = max(0, Int(center.rounded()))
        let count = scene.lines.count
        let low = max(0, focus - 5)
        let high = min(count - 1, focus + 7)
        let indexes: [Int] = low <= high ? Array(low...high) : []
        let glowColor: Color? = glow ? scene.tint(0, opacity: 0.5) : nil

        return LyricStackLayout(center: center, spacing: spacing, leading: leading) {
            ForEach(indexes, id: \.self) { i in
                LyricLineView(
                    text: scene.lines[i].text,
                    translation: scene.showTranslation ? scene.translations[i] : nil,
                    distance: Double(i) - center,
                    isActive: i == scene.activeIndex,
                    fraction: scene.fraction,
                    fontSize: fontSize,
                    weight: weight,
                    leading: leading,
                    glow: glowColor
                )
                .lyricIndex(i)
            }
        }
        .frame(width: width, height: height)
        .animation(.lbInOut(0.7), value: scene.activeIndex)
    }
}

/// One line. The current one is bright with its words lighting up as they are sung; the
/// others sit back, softer and a little smaller the further away they are.
struct LyricLineView: View {
    let text: String
    let translation: String?
    /// Lines from the centre: 0 is the current line, negative ones are behind it.
    let distance: Double
    let isActive: Bool
    let fraction: Double
    let fontSize: CGFloat
    let weight: Font.Weight
    let leading: Bool
    let glow: Color?

    var body: some View {
        let away = abs(distance)
        let behind = distance < -0.01 ? 0.85 : 1.0
        let opacity = isActive ? 1.0 : (0.06 + 0.94 * exp(-0.9 * away)) * behind
        let scale = 0.84 + 0.16 * exp(-1.5 * away)
        let blur = fontSize * 0.035 * min(away, 4)
        let alignment: Alignment = leading ? .leading : .center
        let anchor: UnitPoint = leading ? .leading : .center

        return VStack(alignment: leading ? .leading : .center, spacing: fontSize * 0.16) {
            lineText
            if let translation, !translation.isEmpty {
                Text(translation)
                    .font(.system(size: fontSize * 0.46, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.62))
                    .multilineTextAlignment(leading ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment)
        .scaleEffect(scale, anchor: anchor)
        .opacity(opacity)
        .blur(radius: blur)
        .shadow(color: Color.black.opacity(0.3), radius: fontSize * 0.12, y: fontSize * 0.03)
        .shadow(color: isActive ? (glow ?? Color.clear) : Color.clear, radius: fontSize * 0.5)
        .animation(.lbInOut(0.6), value: distance)
        .animation(.lbOut(0.25), value: isActive)
    }

    private var lineText: some View {
        composed()
            .font(.system(size: fontSize, weight: weight))
            .tracking(-fontSize * 0.012)
            .multilineTextAlignment(leading ? .leading : .center)
            .lineSpacing(fontSize * 0.06)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The line as one piece of text, its sung words in white and the rest dimmer.
    private func composed() -> Text {
        let shown = text.isEmpty ? "♪" : text
        guard isActive else { return Text(shown).foregroundColor(Color.white) }
        let tokens = LineProgress.tokens(shown)
        let lit = LineProgress.litCount(tokens: tokens, fraction: fraction)
        var result = Text("")
        for (i, token) in tokens.enumerated() {
            result = result + Text(token).foregroundColor(i < lit ? Color.white : Color.white.opacity(0.4))
        }
        return result
    }
}

// MARK: - Backgrounds

/// Soft colours from the cover, drifting behind the lyrics.
struct GlowBackground: View {
    let scene: FullScreenScene
    let size: CGSize

    var body: some View {
        let reach = max(size.width, size.height)
        return ZStack {
            LinearGradient(
                colors: [scene.tint(0, brightness: 0.24), scene.tint(2, brightness: 0.14)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            ForEach(0..<5, id: \.self) { k in
                blob(k, reach: reach)
            }
            // Keeps white text readable wherever a bright colour drifts under it.
            Color.black.opacity(0.26)
            RadialGradient(
                colors: [Color.clear, Color.black.opacity(0.5)],
                center: .center, startRadius: reach * 0.22, endRadius: reach * 0.72
            )
        }
    }

    private func blob(_ k: Int, reach: CGFloat) -> some View {
        let t = scene.time * scene.drift
        let phase = Double(k) * 1.37
        let x = size.width * (0.5 + 0.36 * sin(t * (0.9 + 0.13 * Double(k)) + phase))
        let y = size.height * (0.5 + 0.34 * cos(t * (0.7 + 0.11 * Double(k)) + phase * 1.9))
        let radius = reach * (0.30 + 0.06 * Double(k % 3)) * (1 + 0.07 * scene.pulse)
        return Circle()
            .fill(RadialGradient(
                colors: [scene.tint(k, opacity: 0.85), scene.tint(k, opacity: 0)],
                center: .center, startRadius: 0, endRadius: radius
            ))
            .frame(width: radius * 2, height: radius * 2)
            .position(x: x, y: y)
    }
}

/// Near black, with one soft light that crosses the screen very slowly.
struct PosterBackground: View {
    let scene: FullScreenScene
    let size: CGSize

    var body: some View {
        let reach = max(size.width, size.height)
        let t = scene.time * scene.drift * 0.5
        let x = size.width * (0.2 + 0.6 * (0.5 + 0.5 * sin(t)))
        let y = size.height * (0.25 + 0.5 * (0.5 + 0.5 * cos(t * 0.8)))
        return ZStack {
            Color(red: 0.035, green: 0.035, blue: 0.042)
            Circle()
                .fill(RadialGradient(
                    colors: [scene.tint(0, opacity: 0.32 + 0.1 * scene.pulse), scene.tint(0, opacity: 0)],
                    center: .center, startRadius: 0, endRadius: reach * 0.7
                ))
                .frame(width: reach * 1.4, height: reach * 1.4)
                .position(x: x, y: y)
            // A thin rule in the song's colour, at the left edge of the lyrics.
            Rectangle()
                .fill(scene.tint(1, opacity: 0.9))
                .frame(width: max(2, min(size.width, size.height) * 0.005), height: size.height * 0.36)
                .position(x: size.width * 0.05, y: size.height * 0.5)
        }
    }
}

/// The cover, blurred into a haze and darkened, behind a sharp copy of it.
struct StageBackground: View {
    let scene: FullScreenScene
    let size: CGSize

    var body: some View {
        let reach = max(size.width, size.height)
        let t = scene.time * scene.drift
        let breathe = 1.06 + 0.03 * sin(t * 1.3)
        return ZStack {
            Color.black
            if let haze = scene.blurred {
                Image(nsImage: haze)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size.width * 1.2, height: size.height * 1.2)
                    .scaleEffect(breathe)
                    .offset(x: size.width * 0.03 * CGFloat(sin(t)), y: size.height * 0.03 * CGFloat(cos(t * 0.8)))
                    .opacity(0.8)
            } else {
                LinearGradient(
                    colors: [scene.tint(0, brightness: 0.5), scene.tint(1, brightness: 0.35), scene.tint(2, brightness: 0.3)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            }
            Color.black.opacity(0.4)
            RadialGradient(
                colors: [Color.clear, Color.black.opacity(0.55)],
                center: .center, startRadius: reach * 0.25, endRadius: reach * 0.75
            )
        }
    }
}

/// Stacked lines of light in the song's colours. They drift all the time and swell for a
/// moment each time a new line of lyrics begins.
struct AbstractBackground: View {
    let scene: FullScreenScene
    let size: CGSize

    var body: some View {
        let reach = max(size.width, size.height)
        return ZStack {
            LinearGradient(colors: [scene.tint(0, brightness: 0.17), Color.black], startPoint: .top, endPoint: .bottom)
            Circle()
                .fill(RadialGradient(
                    colors: [scene.tint(1, opacity: 0.38), scene.tint(1, opacity: 0)],
                    center: .center, startRadius: 0, endRadius: reach * 0.4
                ))
                .frame(width: reach * 0.8, height: reach * 0.8)
                .position(x: size.width * 0.74, y: size.height * 0.24)
            Canvas { context, canvasSize in
                AbstractArt.draw(&context, size: canvasSize, scene: scene)
            }
            // A dark band behind the lyrics, so the lines of light never fight the words.
            LinearGradient(
                colors: [Color.black.opacity(0), Color.black.opacity(0.5), Color.black.opacity(0)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: size.height * 0.72)
        }
    }
}

enum AbstractArt {
    static let lineCount = 34
    static let steps = 90

    static func draw(_ context: inout GraphicsContext, size: CGSize, scene: FullScreenScene) {
        let t = scene.time * scene.drift
        let pulse = scene.pulse
        for k in 0..<lineCount {
            let f = Double(k) / Double(lineCount - 1)
            let baseY = size.height * (0.10 + 0.80 * f)
            let amplitude = size.height * (0.018 + 0.05 * sin(f * Double.pi))
            var path = Path()
            for s in 0...steps {
                let nx = Double(s) / Double(steps)
                let wave = sin(nx * 5.2 + t * 1.1 + f * 3.1)
                    + 0.55 * sin(nx * 11.3 - t * 0.8 + f * 5.7)
                    + 0.30 * sin(nx * 23.0 + t * 1.7 + f * 9.0)
                // Rises in the middle of the screen when a line changes.
                let swell = pulse * 3.2 * exp(-pow((nx - 0.5) * 4.2, 2)) * sin(f * Double.pi)
                let point = CGPoint(x: size.width * nx, y: baseY + amplitude * (wave + swell))
                if s == 0 {
                    path.move(to: point)
                } else {
                    path.addLine(to: point)
                }
            }
            let colour = scene.along(f)
            context.stroke(path, with: .color(colour.opacity(0.10)), lineWidth: 6)
            context.stroke(path, with: .color(colour.opacity(0.7)), lineWidth: 1.4)
        }
    }
}
