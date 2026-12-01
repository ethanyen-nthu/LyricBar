import AppKit
import Combine
import SwiftUI

/// Borderless panel that floats above other windows without ever taking focus.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Lets the user drag the overlay by clicking anywhere on it.
final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { true }
}

@MainActor
final class OverlayWindowController: NSObject {
    private let panel: OverlayPanel
    private let controller: LyricsController
    private let store: PreferencesStore
    private var cancellables = Set<AnyCancellable>()
    private var applyingFrame = false
    private var isShown = false

    /// The floating window itself (used by the screenshot runner).
    var window: NSWindow { panel }

    init(controller: LyricsController, store: PreferencesStore) {
        self.controller = controller
        self.store = store

        panel = OverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 170),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.contentView = DraggableHostingView(rootView: OverlayView(controller: controller, store: store))

        // Window attributes follow the settings.
        store.$prefs
            .sink { [weak self] prefs in self?.applyWindowSettings(prefs) }
            .store(in: &cancellables)

        // Visibility follows playback, lyrics status and settings. objectWillChange
        // fires before the value changes, so look again on the next turn.
        controller.objectWillChange
            .merge(with: store.objectWillChange)
            .sink { [weak self] _ in
                Task { [weak self] in self?.updateVisibility() }
            }
            .store(in: &cancellables)

        // Remember where the user dragged the window to.
        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification, object: panel)
            .filter { [weak self] _ in !(self?.applyingFrame ?? true) }
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.userMovedWindow() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                self.applyWindowSettings(self.store.prefs)
            }
            .store(in: &cancellables)

        applyWindowSettings(store.prefs)
        updateVisibility()
    }

    // MARK: Visibility

    private func updateVisibility() {
        let visible = controller.shouldShowOverlay(prefs: store.prefs)
        guard visible != isShown else { return }
        isShown = visible

        if visible {
            applyWindowSettings(store.prefs)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                panel.animator().alphaValue = store.prefs.overlayOpacity
            }
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 320_000_000)
                guard let self, !self.isShown else { return }
                self.panel.orderOut(nil)
            }
        }
    }

    // MARK: Window attributes and placement

    private func applyWindowSettings(_ p: Preferences) {
        panel.level = p.showOverFullscreen ? .statusBar : .floating

        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if p.showOverFullscreen { behavior.insert(.fullScreenAuxiliary) }
        panel.collectionBehavior = behavior

        panel.ignoresMouseEvents = p.clickThrough
        panel.isMovableByWindowBackground = !(p.lockPosition || p.clickThrough)
        if isShown { panel.alphaValue = p.overlayOpacity }

        let frame = targetFrame(p)
        if !NSEqualRects(frame, panel.frame) {
            applyingFrame = true
            panel.setFrame(frame, display: true)
            applyingFrame = false
        }
    }

    private func screen(for p: Preferences) -> NSScreen? {
        if !p.displayName.isEmpty, let match = NSScreen.screens.first(where: { $0.localizedName == p.displayName }) {
            return match
        }
        return NSScreen.screens.first
    }

    private func targetFrame(_ p: Preferences) -> NSRect {
        guard let screen = screen(for: p) else { return panel.frame }
        let visible = screen.visibleFrame
        let width = min(p.overlayWidth, visible.width)
        let height = min(p.overlayHeight, visible.height)
        let margin = p.margin

        if p.anchor == .custom {
            var origin = NSPoint(x: p.customX, y: p.customY)
            // Keep it on a screen that still exists.
            let probe = NSPoint(x: origin.x + width / 2, y: origin.y + height / 2)
            let home = NSScreen.screens.first(where: { $0.frame.contains(probe) }) ?? screen
            let area = home.visibleFrame
            origin.x = min(max(origin.x, area.minX), max(area.minX, area.maxX - width))
            origin.y = min(max(origin.y, area.minY), max(area.minY, area.maxY - height))
            return NSRect(x: origin.x, y: origin.y, width: width, height: height)
        }

        let x: CGFloat
        switch p.anchor.column {
        case 0: x = visible.minX + margin
        case 2: x = visible.maxX - width - margin
        default: x = visible.midX - width / 2
        }
        let y: CGFloat
        switch p.anchor.row {
        case 0: y = visible.maxY - height - margin
        case 2: y = visible.minY + margin
        default: y = visible.midY - height / 2
        }
        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func userMovedWindow() {
        let frame = panel.frame
        var p = store.prefs
        guard p.anchor != .custom || p.customX != frame.origin.x || p.customY != frame.origin.y else { return }
        p.anchor = .custom
        p.customX = frame.origin.x
        p.customY = frame.origin.y
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) }),
           screen != NSScreen.screens.first {
            p.displayName = screen.localizedName
        } else if p.displayName != "" {
            p.displayName = NSScreen.screens.first?.localizedName ?? ""
        }
        store.prefs = p
    }
}
