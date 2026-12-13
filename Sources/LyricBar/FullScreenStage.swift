import AppKit
import LyricBarCore
import SwiftUI

// MARK: - The stage

/// One frame of the full-screen lyrics, drawn at `size`. It has no state of its own: give it
/// a scene and it draws that moment. Used by the live window and by the screenshot runner.
struct FullScreenStage: View {
    let scene: FullScreenScene
    let size: CGSize
    /// Set while the person is arranging the parts: each one gets an outline and can be dragged.
    var edit: StageEditor?

    init(scene: FullScreenScene, size: CGSize, edit: StageEditor? = nil) {
        self.scene = scene
        self.size = size
        self.edit = edit
    }

    private var unit: CGFloat { min(size.width, size.height) }
    private var layout: StageLayout { scene.layout }

    var body: some View {
        // Every layer is pinned to exactly the frame's size. A background that is drawn larger
        // than the frame (the cover haze is) would otherwise stretch the stack, and the title
        // and progress bar would be laid out past the edge of the picture.
        ZStack {
            background
                .frame(width: size.width, height: size.height)
                .overlay(Color.black.opacity(scene.dim))
                .clipped()
            lyrics
                .frame(width: size.width, height: size.height)
                .mask(edgeFade)
            if scene.style == .stage, !scene.lines.isEmpty { stageCover.frame(width: size.width, height: size.height) }
            extras
                .frame(width: size.width, height: size.height)
            if let edit, !scene.lines.isEmpty {
                lyricsHandle(edit)
            }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: StageEditor.space)
        .clipped()
    }

    /// The outline to drag the lyrics by: a band across the middle, where the current line is.
    private func lyricsHandle(_ edit: StageEditor) -> some View {
        let offset = layout.lyrics
        let width = lyricsWidth
        return StageChrome(part: .lyrics, title: tr("Lyrics"), size: size, edit: edit)
            .frame(width: width, height: size.height * 0.34)
            .offset(x: lyricsBaseX + offset.dx * size.width, y: offset.dy * size.height)
            .frame(width: size.width, height: size.height)
    }

    /// How wide the lyric column is in each look.
    private var lyricsWidth: CGFloat {
        switch scene.style {
        case .glow: return size.width * 0.80
        case .poster: return size.width * 0.84
        case .stage: return size.width * 0.44
        case .abstract: return size.width * 0.74
        }
    }

    /// Where the column's middle sits, left or right of the middle of the frame, before any move.
    private var lyricsBaseX: CGFloat {
        switch scene.style {
        case .glow, .abstract: return 0
        case .poster: return size.width * 0.085 + lyricsWidth / 2 - size.width / 2
        case .stage:
            let left = (size.width - stageTotalWidth) / 2
            return left + stageCoverSide + size.width * 0.06 + lyricsWidth / 2 - size.width / 2
        }
    }

    private var stageCoverSide: CGFloat { min(size.height * 0.56, size.width * 0.34) }
    private var stageTotalWidth: CGFloat { stageCoverSide + size.width * 0.06 + size.width * 0.44 }
    private var stageCoverBaseX: CGFloat { (size.width - stageTotalWidth) / 2 + stageCoverSide / 2 - size.width / 2 }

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
            let move = layout.lyrics
            switch scene.style {
            case .glow:
                LyricColumn(
                    scene: scene, width: size.width * 0.80, height: size.height,
                    fontSize: unit * 0.085 * scene.textScale, weight: .bold, leading: scene.lyricsAlign.leading(false), spacing: unit * 0.04, glow: true
                )
                .offset(x: move.dx * size.width, y: move.dy * size.height)
            case .poster:
                LyricColumn(
                    scene: scene, width: size.width * 0.84, height: size.height,
                    fontSize: unit * 0.13 * scene.textScale, weight: .heavy, leading: scene.lyricsAlign.leading(true), spacing: unit * 0.055, glow: false
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, size.width * 0.085)
                .offset(x: move.dx * size.width, y: move.dy * size.height)
            case .stage:
                LyricColumn(
                    scene: scene, width: size.width * 0.44, height: size.height,
                    fontSize: unit * 0.068 * scene.textScale, weight: .semibold, leading: scene.lyricsAlign.leading(true), spacing: unit * 0.035, glow: false
                )
                .offset(x: lyricsBaseX + move.dx * size.width, y: move.dy * size.height)
            case .abstract:
                LyricColumn(
                    scene: scene, width: size.width * 0.74, height: size.height,
                    fontSize: unit * 0.078 * scene.textScale, weight: .semibold, leading: scene.lyricsAlign.leading(false), spacing: unit * 0.04, glow: true
                )
                .offset(x: move.dx * size.width, y: move.dy * size.height)
            }
        }
    }

    /// The cover on the cover stage, in its own layer so it can be moved on its own.
    private var stageCover: some View {
        let move = layout.cover
        return cover
            .overlay { if let edit { StageChrome(part: .cover, title: tr("Cover"), size: size, edit: edit) } }
            .scaleEffect(move.scale)
            .offset(x: stageCoverBaseX + move.dx * size.width, y: move.dy * size.height)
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

    // MARK: Cover card and time readout

    /// The cover stage already shows the cover large, so the small card is for the other looks.
    private var showsCoverCard: Bool { scene.showCover && scene.style != .stage }

    /// A small cover beside the song name.
    private var coverCard: some View {
        let side = unit * 0.075
        let radius = unit * 0.009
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
                    .font(.system(size: side * 0.4, weight: .light))
                    .foregroundColor(Color.white.opacity(0.75))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .accessibilityHidden(true)
    }

    /// "1:23  −2:41": time played, then time left.
    static func timeText(elapsed: Double, duration: Double) -> String {
        "\(clock(elapsed))   \u{2212}\(clock(max(duration - elapsed, 0)))"
    }

    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: Song, clock and progress

    private var extras: some View {
        let shift = scene.reduceMotion ? 0 : unit * 0.006 * sin(scene.time * 0.011)
        let margin = unit * 0.05
        let cardSide = unit * 0.075
        return ZStack {
            ZStack {
                if showsCoverCard {
                    placed(.cover, title: tr("Cover"), anchor: .bottomLeading, coverCard)
                        .shadow(color: Color.black.opacity(0.5), radius: 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(margin)
                }
                if scene.showInfo, !scene.title.isEmpty {
                    placed(.info, title: tr("Song"), anchor: .bottomLeading, infoText(height: showsCoverCard ? cardSide : nil))
                        .shadow(color: Color.black.opacity(0.5), radius: 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(margin)
                        .padding(.leading, showsCoverCard ? cardSide + unit * 0.014 : 0)
                }
                if !scene.bars.isEmpty {
                    placed(.bars, title: tr("Sound bars"), anchor: .bottom,
                           SoundBarsView(levels: scene.bars, color: scene.wordTint(0.55))
                            .frame(width: size.width * 0.30, height: unit * 0.13))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, unit * 0.07)
                }
                if scene.showTimes, scene.duration > 0 {
                    placed(.times, title: tr("Time"), anchor: .bottomTrailing,
                           Text(Self.timeText(elapsed: scene.elapsed, duration: scene.duration))
                            .font(.system(size: unit * 0.021, weight: .medium))
                            .monospacedDigit()
                            .foregroundColor(Color.white.opacity(0.7)))
                        .shadow(color: Color.black.opacity(0.5), radius: 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(margin)
                }
                if scene.showClock {
                    placed(.clock, title: tr("Clock"), anchor: .topTrailing,
                           Text(scene.now.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: unit * 0.026, weight: .medium))
                            .monospacedDigit()
                            .foregroundColor(Color.white.opacity(0.7)))
                        .shadow(color: Color.black.opacity(0.5), radius: 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(margin)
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

    /// The song and artist, as a block of two lines.
    private func infoText(height: CGFloat?) -> some View {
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
        .frame(maxWidth: size.width * 0.42, alignment: .leading)
        .frame(height: height, alignment: .leading)
    }

    /// One movable part: moved and sized as the layout says, with an outline to drag it by while
    /// the person is arranging. The outline sits inside the move, so it follows the part.
    private func placed<V: View>(_ part: StagePart, title: String, anchor: UnitPoint, _ content: V) -> some View {
        let move = layout[part]
        return content
            .overlay { if let edit { StageChrome(part: part, title: title, size: size, edit: edit).padding(-8) } }
            .scaleEffect(move.scale, anchor: anchor)
            .offset(x: move.dx * size.width, y: move.dy * size.height)
    }
}

// MARK: - The column of lines

/// The lines around the current one, with the current one in the middle of the column. During
/// an instrumental break a row of dots opens between the line just sung and the next.
struct LyricColumn: View {
    let scene: FullScreenScene
    let width: CGFloat
    let height: CGFloat
    let fontSize: CGFloat
    let weight: Font.Weight
    let leading: Bool
    let spacing: CGFloat
    var glow = false

    private enum Row: Hashable {
        case line(Int)
        case dots
    }

    var body: some View {
        let center = scene.centerLine
        let focus = max(0, Int(floor(center + 0.01)))
        let count = scene.lines.count
        let inBreak = scene.showBreaks && scene.breakElapsed != nil
        let low = max(0, focus - scene.reach.before)
        let high = min(count - 1, focus + scene.reach.after)
        let showLines = low <= high && !(inBreak && scene.reach == .one)
        var rows: [Row] = showLines ? (low...high).map { Row.line($0) } : []
        let after = scene.activeIndex ?? -1
        if inBreak {
            let at = rows.firstIndex { row in
                if case .line(let n) = row { return n > after }
                return false
            }
            if let at { rows.insert(.dots, at: at) } else { rows.append(.dots) }
        }
        let glowColor: Color? = glow ? scene.tint(0, opacity: 0.5) : nil
        let grow = scene.breakGrow

        return LyricStackLayout(center: center, spacing: spacing, leading: leading) {
            ForEach(rows, id: \.self) { row in
                switch row {
                case .line(let i):
                    LyricLineView(
                        text: scene.lines[i].text,
                        translation: scene.showTranslation ? scene.translations[i] : nil,
                        distance: Double(i) - center,
                        isActive: i == scene.activeIndex,
                        fraction: scene.fraction,
                        fontSize: fontSize,
                        weight: weight,
                        leading: leading,
                        glow: glowColor,
                        design: scene.fontDesign,
                        wordEffect: scene.wordEffect,
                        lineEffect: scene.lineEffect,
                        motion: !scene.reduceMotion,
                        time: scene.time,
                        wordTint: { scene.wordTint($0) }
                    )
                    .lyricIndex(i)
                    .transition(.opacity)
                case .dots:
                    BreakDots(fraction: scene.breakFraction, grow: grow, fontSize: fontSize, leading: leading)
                        .lyricGap(at: Double(after) + 0.5, grow: grow)
                }
            }
        }
        .frame(width: width, height: height)
        .animation(.lbInOut(0.7), value: scene.activeIndex)
    }
}

/// Three dots that fill one after another while nobody is singing.
struct BreakDots: View {
    let fraction: Double
    let grow: Double
    let fontSize: CGFloat
    let leading: Bool

    var body: some View {
        let d = fontSize * 0.3
        return HStack(spacing: d * 0.8) {
            ForEach(0..<3, id: \.self) { i in
                let filled = min(max(fraction * 3 - Double(i), 0), 1)
                Circle()
                    .fill(Color.white.opacity(0.28 + 0.72 * filled))
                    .frame(width: d, height: d)
                    .scaleEffect(1 + 0.2 * filled)
            }
        }
        .scaleEffect(0.5 + 0.5 * grow)
        .opacity(grow)
        .frame(maxWidth: .infinity, alignment: leading ? .leading : .center)
        .padding(.leading, leading ? fontSize * 0.06 : 0)
        .frame(height: fontSize * 0.9 * grow)
        .accessibilityHidden(true)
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
    var design: Font.Design = .default
    var wordEffect = FullScreenWordEffect.lightUp
    var lineEffect = FullScreenLineEffect.still
    /// False with Reduce motion on: effects that move are left out.
    var motion = true
    var time = 0.0
    var wordTint: (Double) -> Color = { _ in Color.white }

    var body: some View {
        let away = abs(distance)
        let behind = distance < -0.01 ? 0.85 : 1.0
        let opacity = isActive ? 1.0 : (0.06 + 0.94 * exp(-0.9 * away)) * behind
        let blur = fontSize * 0.035 * min(away, 4)
        let alignment: Alignment = leading ? .leading : .center
        let anchor: UnitPoint = leading ? .leading : .center

        var scale = 0.84 + 0.16 * exp(-1.5 * away)
        var lift: CGFloat = 0
        var halo: Color? = glow
        var haloRadius = fontSize * 0.5
        if isActive {
            switch lineEffect {
            case .still:
                break
            case .zoom:
                if motion { scale *= 1 + 0.07 * min(max(fraction, 0), 1) }
            case .float:
                if motion { lift = CGFloat(sin(time * 1.3)) * fontSize * 0.07 }
            case .breathe:
                let swing = motion ? 0.5 + 0.5 * sin(time * 2.2) : 0.5
                halo = glow ?? Color.white.opacity(0.55)
                haloRadius = fontSize * (0.25 + 0.5 * swing)
            }
        }

        return VStack(alignment: leading ? .leading : .center, spacing: fontSize * 0.16) {
            lineText
            if let translation, !translation.isEmpty {
                Text(translation)
                    .font(.system(size: fontSize * 0.46, weight: .medium, design: design))
                    .foregroundColor(Color.white.opacity(0.62))
                    .multilineTextAlignment(leading ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment)
        .scaleEffect(scale, anchor: anchor)
        .offset(y: lift)
        .opacity(opacity)
        .blur(radius: blur)
        .shadow(color: Color.black.opacity(0.3), radius: fontSize * 0.12, y: fontSize * 0.03)
        .shadow(color: isActive ? (halo ?? Color.clear) : Color.clear, radius: haloRadius)
        .animation(.lbInOut(0.6), value: distance)
        .animation(.lbOut(0.25), value: isActive)
    }

    private var lineText: some View {
        composed()
            .font(.system(size: fontSize, weight: weight, design: design))
            .tracking(-fontSize * 0.012)
            .multilineTextAlignment(leading ? .leading : .center)
            .lineSpacing(fontSize * 0.06)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The line as one piece of text, its sung words highlighted the way the effect says.
    private func composed() -> Text {
        let shown = text.isEmpty ? "♪" : text
        guard isActive, wordEffect != .plain else { return Text(shown).foregroundColor(Color.white) }
        let tokens = LineProgress.tokens(shown)
        let dim = Color.white.opacity(0.4)
        var result = Text("")
        switch wordEffect {
        case .lightUp, .plain:
            let lit = LineProgress.litCount(tokens: tokens, fraction: fraction)
            for (i, token) in tokens.enumerated() {
                result = result + Text(token).foregroundColor(i < lit ? Color.white : dim)
            }
        case .fill:
            let progress = LineProgress.tokenProgress(tokens: tokens, fraction: fraction)
            for (i, token) in tokens.enumerated() {
                result = result + Text(token).foregroundColor(Color.white.opacity(0.4 + 0.6 * progress[i]))
            }
        case .colour:
            let lit = LineProgress.litCount(tokens: tokens, fraction: fraction)
            let last = Double(max(tokens.count - 1, 1))
            for (i, token) in tokens.enumerated() {
                result = result + Text(token).foregroundColor(i < lit ? wordTint(Double(i) / last) : dim)
            }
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
