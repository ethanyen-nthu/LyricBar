// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import Combine
import SwiftUI

// MARK: - State

/// Whether the lyrics window is in "edit layout" mode: outlined, with handles
/// to resize it and a small palette beside it.
@MainActor
final class LayoutEditor: ObservableObject {
    @Published private(set) var isEditing = false

    func begin() { isEditing = true }
    func end() { isEditing = false }
    func toggle() { isEditing.toggle() }
}

// MARK: - Outline and handles drawn over the lyrics window

/// Sits on top of the lyrics while editing. Dragging the middle moves the
/// window; dragging an edge or corner resizes it.
final class EditChromeView: NSView {
    private enum Edge { case left, right, top, bottom }

    var cornerRadius: CGFloat = 20 { didSet { needsDisplay = true } }
    /// Called when a drag starts and when it ends, so the owner can hold off
    /// re-applying saved settings to the window while the user is mid-drag.
    var onInteraction: ((Bool) -> Void)?

    private var activeEdges: Set<Edge> = []
    private var startFrame = NSRect.zero
    private var startMouse = NSPoint.zero

    private let band: CGFloat = 12
    private let minimum = NSSize(width: 260, height: 70)
    private let accent = NSColor(red: 0.89, green: 0.75, blue: 0.48, alpha: 1)

    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        // A faint fill, so the box can still be grabbed when its background is transparent.
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: cornerRadius, yRadius: cornerRadius)
        NSColor(white: 1, alpha: 0.06).setFill()
        outline.fill()

        accent.setStroke()
        outline.lineWidth = 1.5
        var dash: [CGFloat] = [6, 4]
        outline.setLineDash(&dash, count: 2, phase: 0)
        outline.stroke()

        let inset: CGFloat = 8
        let xs = [inset, bounds.midX, bounds.maxX - inset]
        let ys = [inset, bounds.midY, bounds.maxY - inset]
        for (xi, x) in xs.enumerated() {
            for (yi, y) in ys.enumerated() where !(xi == 1 && yi == 1) {
                let handle = NSBezierPath(ovalIn: NSRect(x: x - 5, y: y - 5, width: 10, height: 10))
                NSColor.white.setFill()
                handle.fill()
                handle.lineWidth = 1.5
                accent.setStroke()
                handle.stroke()
            }
        }
    }

    // MARK: Cursors

    override func resetCursorRects() {
        let b = bounds
        let t = band
        addCursorRect(b, cursor: .openHand)
        addCursorRect(NSRect(x: 0, y: t, width: t, height: b.height - 2 * t), cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: b.width - t, y: t, width: t, height: b.height - 2 * t), cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: t, y: 0, width: b.width - 2 * t, height: t), cursor: .resizeUpDown)
        addCursorRect(NSRect(x: t, y: b.height - t, width: b.width - 2 * t, height: t), cursor: .resizeUpDown)
        for corner in [NSRect(x: 0, y: 0, width: t, height: t),
                       NSRect(x: b.width - t, y: 0, width: t, height: t),
                       NSRect(x: 0, y: b.height - t, width: t, height: t),
                       NSRect(x: b.width - t, y: b.height - t, width: t, height: t)] {
            addCursorRect(corner, cursor: .crosshair)
        }
    }

    // MARK: Mouse

    private func edges(at point: NSPoint) -> Set<Edge> {
        var found = Set<Edge>()
        if point.x <= band { found.insert(.left) }
        if point.x >= bounds.width - band { found.insert(.right) }
        if point.y <= band { found.insert(.bottom) }
        if point.y >= bounds.height - band { found.insert(.top) }
        return found
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let point = convert(event.locationInWindow, from: nil)
        activeEdges = edges(at: point)

        if activeEdges.isEmpty {
            // The system runs the whole drag from here and returns on mouse-up.
            onInteraction?(true)
            window.performDrag(with: event)
            onInteraction?(false)
            return
        }
        startFrame = window.frame
        startMouse = NSEvent.mouseLocation
        onInteraction?(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, !activeEdges.isEmpty else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - startMouse.x
        let dy = mouse.y - startMouse.y

        var frame = startFrame
        if activeEdges.contains(.right) { frame.size.width = startFrame.width + dx }
        if activeEdges.contains(.left) {
            frame.origin.x = startFrame.origin.x + dx
            frame.size.width = startFrame.width - dx
        }
        if activeEdges.contains(.top) { frame.size.height = startFrame.height + dy }
        if activeEdges.contains(.bottom) {
            frame.origin.y = startFrame.origin.y + dy
            frame.size.height = startFrame.height - dy
        }

        // Not smaller than a readable line, not larger than the screen. The edge
        // opposite the one being dragged stays where it was.
        let area = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame
        let width = min(max(frame.width, minimum.width), area.width)
        let height = min(max(frame.height, minimum.height), area.height)
        if activeEdges.contains(.left) { frame.origin.x = startFrame.maxX - width }
        if activeEdges.contains(.bottom) { frame.origin.y = startFrame.maxY - height }
        frame.size = NSSize(width: width, height: height)

        window.setFrame(frame, display: true)
    }

    override func mouseUp(with event: NSEvent) {
        guard !activeEdges.isEmpty else { return }
        activeEdges = []
        onInteraction?(false)
    }
}

// MARK: - Palette beside the window

/// Live size of the lyrics window, for the readout in the palette.
@MainActor
final class WindowGeometry: ObservableObject {
    @Published var size: CGSize = .zero
}

private final class PalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// A small floating panel with the controls that matter while editing. It
/// follows the lyrics window, sitting just below it (or above, near the bottom
/// of the screen).
@MainActor
final class EditPaletteController {
    private let panel: PalettePanel
    private weak var overlay: NSWindow?
    private let geometry = WindowGeometry()
    private var observers: [NSObjectProtocol] = []

    var window: NSWindow { panel }

    init(store: PreferencesStore, overlay: NSWindow, onResetSize: @escaping () -> Void, onDone: @escaping () -> Void) {
        self.overlay = overlay
        panel = PalettePanel(
            contentRect: NSRect(x: 0, y: 0, width: EditPaletteView.size.width, height: EditPaletteView.size.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.appearance = NSAppearance(named: .darkAqua)      // a HUD over the lyrics, always dark
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: overlay.level.rawValue + 1)
        panel.collectionBehavior = .lyricPanel(overFullscreen: true)

        let hosting = NSHostingView(rootView: EditPaletteView(
            store: store,
            geometry: geometry,
            onResetSize: onResetSize,
            onDone: onDone
        ))
        hosting.sizingOptions = []
        panel.contentView = hosting

        geometry.size = overlay.frame.size
        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            let token = center.addObserver(forName: name, object: overlay, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.overlayFrameChanged() }
            }
            observers.append(token)
        }
        reposition()
    }

    func show() {
        reposition()
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func close() {
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
        panel.orderOut(nil)
    }

    private func overlayFrameChanged() {
        guard let overlay else { return }
        geometry.size = overlay.frame.size
        reposition()
    }

    private func reposition() {
        guard let overlay else { return }
        let size = panel.frame.size
        let area = (overlay.screen ?? NSScreen.main)?.visibleFrame ?? overlay.frame
        let gap: CGFloat = 14

        var y = overlay.frame.minY - size.height - gap
        if y < area.minY + 8 { y = overlay.frame.maxY + gap }
        if y + size.height > area.maxY - 8 {
            // No room above or below: tuck it inside the window's screen.
            y = max(area.minY + 8, area.maxY - size.height - 8)
        }
        var x = overlay.frame.midX - size.width / 2
        x = min(max(x, area.minX + 8), max(area.minX + 8, area.maxX - size.width - 8))
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

struct EditPaletteView: View {
    static let size = CGSize(width: 580, height: 150)

    @ObservedObject var store: PreferencesStore
    @ObservedObject var geometry: WindowGeometry
    var onResetSize: () -> Void
    var onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(tr("Edit layout"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(UI.textPrimary)
                Text(tr("Drag to move. Pull an edge or corner to resize."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(UI.textSecondary)
                Spacer(minLength: 8)
                Text("\(Int(geometry.size.width.rounded())) × \(Int(geometry.size.height.rounded()))")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(UI.accent)
            }

            HStack(spacing: 14) {
                Text(tr("Background"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(UI.textSecondary)
                    .frame(width: 74, alignment: .leading)
                SegmentedPicker(
                    selection: $store.prefs.backgroundMode,
                    options: BackgroundMode.allCases.map { (value: $0, title: $0.title) }
                )
                .fixedSize()
                Spacer(minLength: 0)
                if store.prefs.backgroundMode != .transparent {
                    MiniSlider(value: $store.prefs.backgroundOpacity, range: 0...1, label: "\(Int((store.prefs.backgroundOpacity * 100).rounded()))%")
                        .frame(width: 150)
                }
            }
            .frame(height: 28)

            HStack(spacing: 14) {
                Text(tr("Text size"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(UI.textSecondary)
                    .frame(width: 74, alignment: .leading)
                MiniSlider(value: $store.prefs.fontSize, range: 14...72, label: "\(Int(store.prefs.fontSize.rounded())) pt")
                    .frame(width: 200)
                Spacer(minLength: 0)
                Button(tr("Reset size"), action: onResetSize)
                    .buttonStyle(PillButtonStyle())
                    .fixedSize()
                Button(tr("Done"), action: onDone)
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .fixedSize()
                // Esc also finishes.
                Button("", action: onDone)
                    .keyboardShortcut(.cancelAction)
                    .frame(width: 0, height: 0)
                    .opacity(0)
            }
            .frame(height: 28)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(UI.windowSolid.opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(UI.edge, lineWidth: 1))
        .preferredColorScheme(.dark)
        .accentColor(store.prefs.uiAccent.color)
        .tint(store.prefs.uiAccent.color)
    }
}

/// A slider with its value beside it, small enough for the palette.
struct MiniSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let label: String

    var body: some View {
        HStack(spacing: 10) {
            LBSlider(value: $value, range: range)
            Text(label)
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(UI.textSecondary)
                .frame(width: 44, alignment: .trailing)
        }
    }
}
