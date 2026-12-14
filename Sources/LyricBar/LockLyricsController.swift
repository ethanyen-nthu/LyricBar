// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import Combine
import LyricBarCore
import SwiftUI

/// A panel that takes no keys and no clicks, so the password box underneath keeps them.
final class LockLyricsPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// The current line and the next one, in the middle of the lock screen: below the clock and
/// above the password box. It shows while the Mac is locked with music playing, and goes
/// when it is unlocked.
@MainActor
final class LockLyricsController {
    private let controller: LyricsController
    private let store: PreferencesStore
    private var panel: LockLyricsPanel?
    private var cancellables = Set<AnyCancellable>()
    private var locked = false
    private var checkTask: Task<Void, Never>?
    private var wantsArtwork = false

    /// True while the full-screen lyrics cover the lock screen, which would hide these anyway.
    var covered = false {
        didSet { if covered != oldValue { refresh() } }
    }

    var window: NSWindow? { panel }

    init(controller: LyricsController, store: PreferencesStore) {
        self.controller = controller
        self.store = store
        // A published value changes after its sink runs, so look on the next turn.
        store.$prefs
            .map { [$0.lockScreenMiddle ? 1 : 0, $0.appEnabled ? 1 : 0, $0.lockScreenMiddleHeight, $0.lockScreenMiddleX, $0.lockScreenCover ? 1 : 0, $0.lockScreenPrevious ? 1 : 0, $0.lockScreenWidth, $0.lockScreenBlockHeight] }
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }
            .store(in: &cancellables)
        controller.$snapshot
            .map { $0?.isPlaying == true }
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }
            .store(in: &cancellables)
        controller.$status
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }
            .store(in: &cancellables)
    }

    func setLocked(_ value: Bool) {
        guard value != locked else { return }
        locked = value
        if !value { covered = false }
        refresh()
    }

    /// Why nothing shows, or what shows, for "Copy Diagnostics".
    func report() -> String {
        let p = store.prefs
        guard p.lockScreenMiddle else { return "off" }
        guard let panel else {
            if !locked { return "on, waiting for the lock screen" }
            if covered { return "on, hidden under the full-screen lyrics" }
            if controller.snapshot?.isPlaying != true { return "on, locked, but no music is playing" }
            if !controller.hasLyrics { return "on, locked, but this song has no lyrics showing" }
            return "on, locked, but the window was not made"
        }
        let f = panel.frame
        let cover = p.lockScreenCover
            ? "\(p.lockScreenCoverPlace.rawValue), picture \(controller.artwork.map { "\(Int($0.size.width)) x \(Int($0.size.height))" } ?? "not loaded")"
            : "off"
        let lines = "line before \(p.lockScreenPrevious ? "on" : "off"), next line \(p.lockScreenNext ? "on" : "off")"
        return String(format: "showing %.0f x %.0f at %.0f, %.0f (%.0f%% across, %.0f%% down the screen), level %d, drawn by the system: %@, layer above the lock screen: %@, cover: %@, %@",
                      f.width, f.height, f.minX, f.minY, Double(p.lockScreenMiddleX) * 100, Double(p.lockScreenMiddleHeight) * 100, panel.level.rawValue,
                      WindowProbe.isOnScreen(panel) ? "yes" : "NO", LockScreenSpace.shared.status, cover, lines)
    }

    /// After the display or the Mac wakes: put the window back into the layer and in front, in case it was lost.
    func reassert() {
        guard let panel else { return }
        LockScreenSpace.shared.add(panel)
        panel.orderFrontRegardless()
        EventLog.shared.note("lock screen: the middle lyrics were put back in front after waking")
    }

    private func refresh() {
        let p = store.prefs
        let playing = controller.snapshot?.isPlaying == true && !controller.demoMode && controller.hasLyrics
        if locked, p.lockScreenMiddle, p.appEnabled, playing, !covered {
            show()
        } else {
            hide()
        }
    }

    private func targetScreen() -> NSScreen? {
        NSScreen.screens.first ?? NSScreen.main
    }

    /// Where the person put it (the middle of the screen, a little above halfway, until they choose).
    private func frame(on screen: NSScreen) -> NSRect {
        LockLyricsLayout.frame(on: screen, prefs: store.prefs)
    }

    private func show() {
        guard let screen = targetScreen() else { return }
        let target = frame(on: screen)
        if let panel {
            if panel.frame != target { panel.setFrame(target, display: true) }
            if wantsArtwork != store.prefs.lockScreenCover {
                wantsArtwork = store.prefs.lockScreenCover
                controller.setArtworkWanted(wantsArtwork)
            }
            return
        }
        let w = LockLyricsPanel(contentRect: target, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = .inLockScreenSpace
        w.collectionBehavior = .lyricPanel(overFullscreen: true)
        w.canBecomeVisibleWithoutLogin = true
        w.ignoresMouseEvents = true
        w.title = tr("Lyrics on the lock screen")
        let host = FlatHostingView(rootView: LockLyricsView(controller: controller, store: store))
        host.frame = NSRect(origin: .zero, size: target.size)
        host.autoresizingMask = [.width, .height]
        w.contentView = host
        w.setFrame(target, display: true)
        panel = w
        // A window in the ordinary layers sits under the lock screen; this moves it above, before it is shown.
        let moved = LockScreenSpace.shared.add(w)
        w.orderFrontRegardless()
        wantsArtwork = store.prefs.lockScreenCover
        controller.setArtworkWanted(wantsArtwork)
        EventLog.shared.note("lock screen: lyrics in the middle shown (layer above the lock screen: \(moved ? "used" : "NOT available, " + LockScreenSpace.shared.status))")
        // Write down whether the system really draws it.
        checkTask?.cancel()
        checkTask = Task { @MainActor [weak self] in
            for delay in [1.0, 4.0] {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled, let self, self.panel != nil else { return }
                EventLog.shared.note("lock screen, \(Int(delay)) s after the middle lyrics showed: \(self.report())")
            }
        }
    }

    private func hide() {
        checkTask?.cancel()
        checkTask = nil
        guard let w = panel else { return }
        panel = nil
        if wantsArtwork {
            wantsArtwork = false
            controller.setArtworkWanted(false)
        }
        w.orderOut(nil)
        w.contentView = nil
        w.close()
        EventLog.shared.note("lock screen: lyrics in the middle taken away")
    }
}

/// How the parts of the lock screen sit: the cover above, left or right of the lines, the song
/// above or below them, everything left, centred or right. The real window and the preview
/// a person drags both use it, so what they see is what they get.
struct LockBlock<Cover: View, Current: View, Footer: View>: View {
    let prefs: Preferences
    let hasCover: Bool
    let title: String
    let artist: String
    let previous: String
    let next: String
    /// Which line each of the three is, so one that moves from "next" to "now" is followed, not replaced.
    let ids: LockLineIDs
    let cover: Cover
    let current: Current
    let footer: Footer
    /// Set while the person is arranging the parts: each one is outlined and can be dragged.
    var edit: LockBlockEditor?

    init(
        prefs: Preferences,
        hasCover: Bool,
        title: String,
        artist: String,
        previous: String,
        next: String,
        ids: LockLineIDs = LockLineIDs(),
        edit: LockBlockEditor? = nil,
        @ViewBuilder cover: () -> Cover,
        @ViewBuilder current: () -> Current,
        @ViewBuilder footer: () -> Footer
    ) {
        self.prefs = prefs
        self.hasCover = hasCover
        self.title = title
        self.artist = artist
        self.previous = previous
        self.next = next
        self.ids = ids
        self.edit = edit
        self.cover = cover()
        self.current = current()
        self.footer = footer()
    }

    var body: some View {
        GeometryReader { box in
            content(box.size)
                .coordinateSpace(name: LockBlockEditor.space)
        }
    }

    /// One movable part: moved and sized as the layout says, with an outline to drag it by while
    /// the person is arranging. The outline sits inside the move, so it follows the part.
    private func placed<V: View>(_ part: LockBlockPart, title: String, anchor: UnitPoint, in box: CGSize, _ content: V) -> some View {
        let move = prefs.lockScreenLayout[part]
        return content
            .overlay { if let edit { LockBlockChrome(part: part, title: title, size: box, edit: edit).padding(-6) } }
            .scaleEffect(move.scale, anchor: anchor)
            .offset(x: move.dx * box.width, y: move.dy * box.height)
    }

    @ViewBuilder
    private func content(_ box: CGSize) -> some View {
        let p = prefs
        let size = CGFloat(min(max(p.lockScreenTextSize, 16), 72))
        let align = p.lockScreenAlign
        let side = p.lockScreenCoverPlace != .above
        let showSong = p.lockScreenSong && !title.isEmpty
        let anchor: UnitPoint = {
            switch align {
            case .leading: return .leading
            case .center: return .center
            case .trailing: return .trailing
            }
        }()
        let song = placed(.song, title: tr("Song"), anchor: anchor, in: box, VStack(alignment: align.horizontal, spacing: 2) {
            Text(title)
                .font(.system(size: 19, weight: .semibold))
                .lineLimit(1)
            if !artist.isEmpty {
                Text(artist)
                    .font(.system(size: 15, weight: .medium))
                    .opacity(0.72)
                    .lineLimit(1)
            }
        })
        let lines = placed(.lines, title: tr("Lyrics"), anchor: anchor, in: box,
                           LockLines(previous: previous, next: next, ids: ids, size: size, align: align, current: current))
        let placedCover = placed(.cover, title: tr("Cover"), anchor: .center, in: box, cover)
        let placedFooter = placed(.footer, title: tr("Progress"), anchor: anchor, in: box, footer)
        let text = VStack(alignment: align.horizontal, spacing: 12) {
            if showSong && !p.lockScreenSongBelow { song }
            lines
            if showSong && p.lockScreenSongBelow { song }
            placedFooter
        }
        .multilineTextAlignment(align.textAlignment)
        .frame(maxWidth: .infinity, alignment: align.alignment)
        Group {
            if hasCover && side {
                LockSideBySide(coverOnLeft: p.lockScreenCoverPlace == .left, spacing: 22) {
                    placedCover
                    text
                }
            } else if hasCover {
                VStack(alignment: align.horizontal, spacing: 14) {
                    placedCover
                    text
                }
            } else {
                text
            }
        }
        .foregroundStyle(p.lockScreenColor.color)
        .shadow(color: .black.opacity(0.6), radius: 8, x: 0, y: 1)
        .padding(.horizontal, p.lockScreenBacking > 0 ? 30 : 0)
        .padding(.vertical, p.lockScreenBacking > 0 ? 22 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: align.alignment)
        .background {
            if p.lockScreenBacking > 0 {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.black.opacity(min(max(p.lockScreenBacking, 0), 0.8)))
            }
        }
    }
}

/// What the lock-screen preview tells its owner while a part is dragged: which part, how far as
/// fractions of the block so far, and whether the finger has lifted.
struct LockBlockEditor {
    static let space = "lyricbar.lockblock"
    var drag: (LockBlockPart, CGSize, Bool) -> Void
}

/// The dashed outline and name tag of a part of the lock-screen block while it is being arranged.
struct LockBlockChrome: View {
    let part: LockBlockPart
    let title: String
    let size: CGSize
    let edit: LockBlockEditor

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        shape
            .fill(Color.white.opacity(0.07))
            .overlay(shape.strokeBorder(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            .overlay(alignment: .topLeading) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white))
                    .offset(x: 4, y: -17)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(LockBlockEditor.space))
                    .onChanged { value in
                        edit.drag(part, CGSize(width: value.translation.width / max(size.width, 1), height: value.translation.height / max(size.height, 1)), false)
                    }
                    .onEnded { value in
                        edit.drag(part, CGSize(width: value.translation.width / max(size.width, 1), height: value.translation.height / max(size.height, 1)), true)
                    }
            )
            .accessibilityLabel(title)
            .accessibilityHint(tr("Drag to move"))
    }
}

/// What the lock screen shows: the cover, the song, the lyrics, the progress.
private struct LockLyricsView: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore

    var body: some View {
        let p = store.prefs
        let items = controller.items
        let at = controller.itemIndex.flatMap { items.indices.contains($0) ? $0 : nil }
        let current = controller.currentText ?? ""
        // The lines come from the same list the top bar follows, so a stretch of music is a ♪ here
        // too, and it is the "next line" before it comes.
        let slot: (Int) -> (id: Int, text: String)? = { k in
            guard items.indices.contains(k), let text = controller.text(of: items[k]) else { return nil }
            return (items[k].id, text)
        }
        let before = p.lockScreenPrevious ? at.flatMap { slot($0 - 1) } : nil
        let after = p.lockScreenNext ? slot((at ?? -1) + 1) : nil
        let ids = LockLineIDs(previous: before?.id ?? LockLineIDs.none - 1, current: at.map { items[$0].id } ?? LockLineIDs.none, next: after?.id ?? LockLineIDs.none - 2)
        let song = controller.snapshot
        let progress = p.lockScreenWordMode == .off ? nil : controller.topBarProgress()
        let art = p.lockScreenCover ? controller.artwork : nil
        let coverSize = CGFloat(min(max(p.lockScreenCoverSize, 48), 260))
        LockBlock(
            prefs: p,
            hasCover: art != nil,
            title: song?.title ?? "",
            artist: song?.artist ?? "",
            previous: before?.text ?? "",
            next: after?.text ?? "",
            ids: ids,
            cover: {
                if let art {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: coverSize, height: coverSize)
                        .clipShape(RoundedRectangle(cornerRadius: coverSize * 0.14, style: .continuous))
                        .shadow(color: .black.opacity(0.45), radius: 10, x: 0, y: 3)
                }
            },
            current: {
                Group {
                    if let progress {
                        TopBarWords(text: current, color: p.lockScreenColor.color, mode: p.lockScreenWordMode, progress: progress, label: "lock screen")
                    } else {
                        Text(current)
                    }
                }
            },
            footer: {
                if (p.lockScreenProgress || p.lockScreenTimes), let song, song.duration > 0 {
                    LockProgressView(snapshot: song, bar: p.lockScreenProgress, times: p.lockScreenTimes, color: p.lockScreenColor.color)
                }
            }
        )
    }
}

/// The cover and the lines side by side. The cover keeps its own size and the lines get the rest of
/// the width, so neither can end up with no room: the lines never get less than a small column.
/// The first of the two views is the cover, the second the lines.
private struct LockSideBySide: Layout {
    var coverOnLeft: Bool
    var spacing: CGFloat

    private func widths(_ proposal: ProposedViewSize, _ subviews: Subviews) -> (total: CGFloat, cover: CGFloat, text: CGFloat) {
        let cover = subviews[0].sizeThatFits(.unspecified).width
        if let w = proposal.width, w.isFinite {
            return (w, cover, max(120, w - cover - spacing))
        }
        let natural = subviews[1].sizeThatFits(.unspecified).width
        return (cover + spacing + natural, cover, natural)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let w = widths(proposal, subviews)
        let coverSize = subviews[0].sizeThatFits(.unspecified)
        let textSize = subviews[1].sizeThatFits(ProposedViewSize(width: w.text, height: nil))
        return CGSize(width: w.total, height: max(coverSize.height, textSize.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let w = widths(ProposedViewSize(width: bounds.width, height: bounds.height), subviews)
        let coverSize = subviews[0].sizeThatFits(.unspecified)
        let textSize = subviews[1].sizeThatFits(ProposedViewSize(width: w.text, height: nil))
        let coverX = coverOnLeft ? bounds.minX : bounds.maxX - coverSize.width
        let textX = coverOnLeft ? bounds.minX + coverSize.width + spacing : bounds.minX
        subviews[0].place(at: CGPoint(x: coverX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(coverSize))
        subviews[1].place(at: CGPoint(x: textX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: w.text, height: textSize.height))
    }
}

/// Which line is which on the lock screen. The same line keeps the same number as it moves
/// from "next" to "now" to "before".
struct LockLineIDs: Equatable {
    var previous = -1
    var current = 0
    var next = 1
    /// For a place with no line: far from any real line number.
    static let none = -10_000
}

/// The lines on the lock screen: the one before, the one being sung and the one after. Each
/// keeps its own identity, so when the song moves on, the next line travels up into the middle
/// and grows into the current one, the line that was current shrinks and moves up, and a new
/// next line comes in from below. Nothing vanishes in one place and appears in another.
struct LockLines<Current: View>: View {
    let previous: String
    let next: String
    let ids: LockLineIDs
    let size: CGFloat
    let align: TextAlignChoice
    let current: Current

    private enum Role { case previous, current, next }

    private struct Row: Identifiable {
        var id: Int
        var role: Role
        var text: String
    }

    private var rows: [Row] {
        var rows: [Row] = []
        if !previous.isEmpty { rows.append(Row(id: ids.previous, role: .previous, text: previous)) }
        rows.append(Row(id: ids.current, role: .current, text: ""))
        if !next.isEmpty { rows.append(Row(id: ids.next, role: .next, text: next)) }
        return rows
    }

    /// The lines around the current one are drawn at the same size and shrunk, so a line that
    /// becomes the current one grows smoothly instead of being redrawn at another size.
    private var sideScale: CGFloat { min(1, max(13, size * 0.6) / max(size, 1)) }

    private var anchorX: CGFloat {
        switch align {
        case .leading: return 0
        case .center: return 0.5
        case .trailing: return 1
        }
    }

    var body: some View {
        let shown = rows
        LockLineStack(anchor: anchorX, spacing: 10) {
            ForEach(shown) { row in
                content(row)
                    .frame(maxWidth: .infinity, alignment: align.alignment)
                    .scaleEffect(row.role == .current ? 1 : sideScale, anchor: UnitPoint(x: anchorX, y: 0))
                    .opacity(row.role == .current ? 1 : (row.role == .previous ? 0.5 : 0.62))
                    .layoutValue(key: LineScaleKey.self, value: row.role == .current ? 1 : sideScale)
                    .transition(transition(for: row.role))
            }
        }
        .animation(Animation.lbReduced(.timingCurve(0.45, 0, 0.2, 1, duration: 0.42)), value: shown.map { $0.id * 4 + ($0.role == .current ? 1 : $0.role == .next ? 2 : 3) })
    }

    @ViewBuilder
    private func content(_ row: Row) -> some View {
        if row.role == .current {
            current
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .lineLimit(2)
                .minimumScaleFactor(0.6)
        } else {
            Text(row.text)
                .font(.system(size: size, weight: .medium, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private func transition(for role: Role) -> AnyTransition {
        switch role {
        case .previous: return .asymmetric(insertion: .opacity, removal: .opacity.combined(with: .offset(y: -10)))
        case .current: return .opacity
        case .next: return .asymmetric(insertion: .opacity.combined(with: .offset(y: 14)), removal: .opacity)
        }
    }
}

/// How much a line is shrunk, told to the stack so it leaves only the room the shrunk line takes.
private struct LineScaleKey: LayoutValueKey {
    static let defaultValue: CGFloat = 1
}

/// Stacks lines top to bottom, each at its own scale. A line is asked for the width it would
/// have at full size, so it wraps as it will once it is shrunk, and is placed so that the
/// shrunk line sits on the chosen side (left, middle, right) of the block.
private struct LockLineStack: Layout {
    var anchor: CGFloat
    var spacing: CGFloat

    private func width(_ proposal: ProposedViewSize, _ subviews: Subviews) -> CGFloat {
        if let w = proposal.width, w.isFinite { return w }
        return subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = width(proposal, subviews)
        var height: CGFloat = 0
        for (i, sub) in subviews.enumerated() {
            let s = max(sub[LineScaleKey.self], 0.1)
            height += sub.sizeThatFits(ProposedViewSize(width: w / s, height: nil)).height * s
            if i > 0 { height += spacing }
        }
        return CGSize(width: w, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for sub in subviews {
            let s = max(sub[LineScaleKey.self], 0.1)
            let w = bounds.width / s
            let natural = sub.sizeThatFits(ProposedViewSize(width: w, height: nil))
            let x = bounds.minX + (bounds.width - w) * anchor
            sub.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: w, height: natural.height))
            y += natural.height * s + spacing
        }
    }
}

/// A thin bar and the time played and left, moving with the song.
struct LockProgressView: View {
    let snapshot: PlaybackSnapshot
    let bar: Bool
    let times: Bool
    var color: Color = .white

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let position = min(max(snapshot.position(at: ProcessInfo.processInfo.systemUptime), 0), snapshot.duration)
            let readout = PlaybackClock.readout(position: position, duration: snapshot.duration)
            VStack(spacing: 5) {
                if bar {
                    GeometryReader { box in
                        ZStack(alignment: .leading) {
                            Capsule().fill(color.opacity(0.28))
                            Capsule().fill(color.opacity(0.92))
                                .frame(width: box.size.width * CGFloat(PlaybackClock.fraction(position: position, duration: snapshot.duration)))
                        }
                    }
                    .frame(height: 4)
                }
                if times {
                    HStack {
                        Text(readout.played)
                        Spacer()
                        Text(readout.left)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .opacity(0.72)
                }
            }
            .frame(maxWidth: 380)
        }
    }
}
