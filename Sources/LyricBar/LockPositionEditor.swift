// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

/// Where the lyrics sit on the lock screen: the same numbers for the real window and for the
/// preview a person drags around to choose them.
enum LockLyricsLayout {
    static let defaultHeight: CGFloat = 360
    static let defaultWidth = 0.55
    static let centre = (x: 0.5, y: 0.46)

    /// The space's width: a share of the screen's, never wider than the screen less a margin.
    static func width(on screen: NSScreen, fraction: Double = defaultWidth) -> CGFloat {
        min(screen.frame.width - 80, max(360, screen.frame.width * CGFloat(fraction)))
    }

    /// The window for a centre given as fractions of the screen: across from the left edge, and
    /// down from the top. Kept on the screen.
    static func frame(
        on screen: NSScreen,
        x: Double,
        y: Double,
        widthFraction: Double = defaultWidth,
        height: CGFloat = defaultHeight
    ) -> NSRect {
        let area = screen.frame
        let width = width(on: screen, fraction: widthFraction)
        let height = min(max(height, 160), max(160, area.height - 80))
        let halfWidth = width / 2
        let cx = min(max(area.minX + area.width * CGFloat(x), area.minX + halfWidth), area.maxX - halfWidth)
        let cy = min(max(area.maxY - area.height * CGFloat(y), area.minY + height / 2), area.maxY - height / 2)
        return NSRect(x: cx - halfWidth, y: cy - height / 2, width: width, height: height)
    }

    /// The window for the person's choices.
    static func frame(on screen: NSScreen, prefs p: Preferences) -> NSRect {
        frame(on: screen, x: p.lockScreenMiddleX, y: p.lockScreenMiddleHeight, widthFraction: p.lockScreenWidth, height: CGFloat(p.lockScreenBlockHeight))
    }

    /// The fractions a window's centre stands for.
    static func fractions(of frame: NSRect, on screen: NSScreen) -> (x: Double, y: Double) {
        let area = screen.frame
        let x = Double((frame.midX - area.minX) / max(area.width, 1))
        let y = Double((area.maxY - frame.midY) / max(area.height, 1))
        return (min(max(x, 0.05), 0.95), min(max(y, 0.1), 0.9))
    }
}

/// A panel that can be dragged by its background and still press its buttons.
private final class PositionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Shows a preview of the lock-screen lyrics on the screen, to drag to where they should go.
/// The place is saved when the person presses Done, and "Reset" puts it back in the middle.
@MainActor
final class LockPositionEditor {
    private let store: PreferencesStore
    private var panel: PositionPanel?

    var isEditing: Bool { panel != nil }
    var window: NSWindow? { panel }

    init(store: PreferencesStore) {
        self.store = store
    }

    func begin(arranging: Bool = false) {
        guard panel == nil, let screen = NSScreen.screens.first ?? NSScreen.main else { return }
        let p = store.prefs
        let target = LockLyricsLayout.frame(on: screen, prefs: p)
        let w = PositionPanel(contentRect: target, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.level = .floating
        w.hidesOnDeactivate = false
        w.isMovableByWindowBackground = true
        w.collectionBehavior = .lyricPanel(overFullscreen: true)
        w.title = tr("Place the lyrics on the lock screen")
        let host = FlatHostingView(rootView: LockPositionView(
            store: store,
            done: { [weak self] in self?.finish() },
            reset: { [weak self] in self?.resetToMiddle() },
            // Dragging a part must not drag the window with it.
            setMovable: { [weak self] movable in self?.panel?.isMovableByWindowBackground = movable },
            arranging: arranging
        ))
        if arranging { w.isMovableByWindowBackground = false }
        host.frame = NSRect(origin: .zero, size: target.size)
        host.autoresizingMask = [.width, .height]
        w.contentView = host
        w.setFrame(target, display: true)
        panel = w
        w.orderFrontRegardless()
        w.makeKey()
        EventLog.shared.note("lock screen: placing the lyrics")
    }

    /// Saves where the preview was left and puts it away.
    func finish() {
        guard let w = panel, let screen = w.screen ?? NSScreen.screens.first else { close(); return }
        let place = LockLyricsLayout.fractions(of: w.frame, on: screen)
        store.prefs.lockScreenMiddleX = place.x
        store.prefs.lockScreenMiddleHeight = place.y
        EventLog.shared.note(String(format: "lock screen: lyrics placed at %.0f%% across, %.0f%% down", place.x * 100, place.y * 100))
        close()
    }

    private func resetToMiddle() {
        guard let w = panel, let screen = w.screen ?? NSScreen.screens.first else { return }
        let p = store.prefs
        w.setFrame(
            LockLyricsLayout.frame(on: screen, x: LockLyricsLayout.centre.x, y: LockLyricsLayout.centre.y, widthFraction: p.lockScreenWidth, height: CGFloat(p.lockScreenBlockHeight)),
            display: true, animate: true
        )
    }

    /// Puts the preview away without saving (the app is closing, say).
    func close() {
        guard let w = panel else { return }
        panel = nil
        w.orderOut(nil)
        w.contentView = nil
        w.close()
    }
}

/// What the preview shows: the lyrics as they will look, with the person's own choices of size,
/// cover and extra lines, over a dashed outline of the space they take.
private struct LockPositionView: View {
    @ObservedObject var store: PreferencesStore
    var done: () -> Void
    var reset: () -> Void
    var setMovable: (Bool) -> Void

    /// False: the whole block is dragged by its background. True: each part is outlined and dragged on its own.
    @State private var arranging: Bool
    @State private var dragBase: LockBlockLayout?
    @State private var draft: LockBlockLayout?

    init(store: PreferencesStore, done: @escaping () -> Void, reset: @escaping () -> Void, setMovable: @escaping (Bool) -> Void, arranging: Bool) {
        self.store = store
        self.done = done
        self.reset = reset
        self.setMovable = setMovable
        _arranging = State(initialValue: arranging)
    }

    private var editor: LockBlockEditor {
        LockBlockEditor { part, fraction, ended in
            let base = dragBase ?? store.prefs.lockScreenLayout
            if dragBase == nil { dragBase = base }
            let moved = base.moved(part, dx: Double(fraction.width), dy: Double(fraction.height))
            if ended {
                store.prefs.lockScreenLayout = moved
                dragBase = nil
                draft = nil
            } else {
                draft = moved
            }
        }
    }

    /// The person's choices, with the part being dragged shown where it is now.
    private var shown: Preferences {
        var p = store.prefs
        if let draft { p.lockScreenLayout = draft }
        return p
    }

    var body: some View {
        let p = shown
        let coverSize = CGFloat(min(max(p.lockScreenCoverSize, 48), 260))
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.black.opacity(0.55))
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            LockBlock(
                prefs: p,
                hasCover: p.lockScreenCover,
                title: tr("Song title"),
                artist: tr("Artist"),
                previous: p.lockScreenPrevious ? tr("The line before") : "",
                next: p.lockScreenNext ? tr("The next line") : "",
                edit: arranging ? editor : nil,
                cover: {
                    RoundedRectangle(cornerRadius: coverSize * 0.14, style: .continuous)
                        .fill(Color.white.opacity(0.18))
                        .frame(width: coverSize, height: coverSize)
                        .overlay(Image(systemName: "music.note").font(.system(size: coverSize * 0.33)).foregroundStyle(p.lockScreenColor.color.opacity(0.8)))
                },
                current: { Text(tr("The line being sung")) },
                footer: {
                    if p.lockScreenProgress || p.lockScreenTimes {
                        LockProgressView(
                            snapshot: PlaybackSnapshot.lockPreviewSample,
                            bar: p.lockScreenProgress,
                            times: p.lockScreenTimes,
                            color: p.lockScreenColor.color
                        )
                    }
                }
            )
            // The parts are measured against the whole block, as on the lock screen, so while they
            // are arranged it fills the preview; to move the block it keeps clear of the buttons.
            .padding(.horizontal, arranging ? 0 : 24)
            .padding(.vertical, arranging ? 0 : 44)
            VStack {
                Text(arranging ? tr("Drag the cover, song, lyrics or progress to where they should sit") : tr("Drag this to where the lyrics should sit on the lock screen"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.black.opacity(0.5)))
                    .padding(.top, 14)
                Spacer()
                HStack(spacing: 10) {
                    Button(arranging ? tr("Move the block") : tr("Arrange the parts")) {
                        arranging.toggle()
                        setMovable(!arranging)
                    }
                    .buttonStyle(PreviewButtonStyle(filled: false))
                    if arranging {
                        Button(tr("Put parts back")) { store.prefs.lockScreenLayout = LockBlockLayout() }
                            .buttonStyle(PreviewButtonStyle(filled: false))
                            .disabled(store.prefs.lockScreenLayout.isDefault)
                    } else {
                        Button(tr("Put back in the middle"), action: reset)
                            .buttonStyle(PreviewButtonStyle(filled: false))
                    }
                    Button(tr("Done"), action: done)
                        .buttonStyle(PreviewButtonStyle(filled: true))
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.bottom, 14)
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

/// Buttons for the dark preview: white on dark whatever the app's theme is.
private struct PreviewButtonStyle: ButtonStyle {
    let filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(filled ? Color.black : Color.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(filled ? Color.white : Color.white.opacity(configuration.isPressed ? 0.3 : 0.18))
            )
            .opacity(configuration.isPressed && filled ? 0.8 : 1)
    }
}

extension PlaybackSnapshot {
    /// A song part-way through, for the preview.
    static let lockPreviewSample = PlaybackSnapshot(
        trackID: "preview", title: "", artist: "", album: "", duration: 215,
        artworkURL: nil, isPlaying: false, position: 83, sampledAt: 0
    )
}
