// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import SwiftUI

/// Stands in for the blurred desktop when the screenshot runner draws a window. Screenshots
/// can't capture real blur, so this gives the translucent layers something to sit on.
private final class WallpaperStandIn: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let colors = dark
            ? [NSColor(srgbRed: 0.13, green: 0.17, blue: 0.26, alpha: 1), NSColor(srgbRed: 0.24, green: 0.15, blue: 0.23, alpha: 1)]
            : [NSColor(srgbRed: 0.74, green: 0.81, blue: 0.92, alpha: 1), NSColor(srgbRed: 0.95, green: 0.85, blue: 0.83, alpha: 1)]
        NSGradient(colors: colors)?.draw(in: bounds, angle: -35)
    }
}

/// A chromeless-title window hosting a SwiftUI view, for settings and
/// lyric search. The content runs under the title bar; the traffic lights float
/// over it. The window itself is glass: a behind-window blur that the translucent
/// sidebar and page tints sit on.
@MainActor
final class AuxWindow: NSObject, NSWindowDelegate {
    /// Set by the screenshot runner, which can't capture a real blur.
    static var simulateWallpaper = false

    private var window: NSWindow?
    private var isFilled = false
    private let title: String
    private let size: CGSize
    private let makeContent: () -> AnyView
    var onClose: (() -> Void)?
    var nsWindow: NSWindow? { window }

    init<V: View>(title: String, size: CGSize, @ViewBuilder content: @escaping () -> V) {
        self.title = title
        self.size = size
        self.makeContent = { AnyView(content()) }
    }

    func show() {
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            w.title = title                       // kept for Mission Control and VoiceOver
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.appearance = PreferencesStore.shared.prefs.uiAppearance.nsAppearance
            w.isOpaque = false
            w.backgroundColor = .clear
            w.standardWindowButton(.zoomButton)?.isEnabled = false
            w.delegate = self
            w.center()
            window = w
        }
        if let window, !isFilled { fill(window) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func fill(_ w: NSWindow) {
        // The window is a fixed size; the SwiftUI view fills it, title bar included.
        let hosting = NSHostingView(rootView: makeContent())
        hosting.sizingOptions = []
        let base: NSView
        if Self.simulateWallpaper {
            base = WallpaperStandIn()
        } else {
            let glass = NSVisualEffectView()
            // The system's sidebar material, as in System Settings, kept blurred when the
            // window isn't in front: a sidebar that goes flat the moment it loses focus
            // doesn't read as glass at all.
            glass.material = .sidebar
            glass.blendingMode = .behindWindow
            glass.state = .active
            base = glass
        }
        base.frame = NSRect(origin: .zero, size: size)
        hosting.frame = base.bounds
        hosting.autoresizingMask = [.width, .height]
        base.addSubview(hosting)
        w.contentView = base
        w.setContentSize(size)
        isFilled = true
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
        // What is in it goes too, or it would go on drawing for nobody. The window itself stays, and with it its place.
        Task { [weak self] in
            guard let self, let window = self.window, !window.isVisible, !window.isMiniaturized else { return }
            window.contentView = NSView(frame: NSRect(origin: .zero, size: self.size))
            self.isFilled = false
        }
    }
}
