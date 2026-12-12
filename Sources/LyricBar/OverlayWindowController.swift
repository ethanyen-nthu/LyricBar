import AppKit
import Combine
import SwiftUI

/// Borderless panel that floats above other windows without ever taking focus.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Lets the user drag the overlay by clicking anywhere on it. With click-to-seek on, the view
/// takes the mouse itself: a press that moves the window is a drag, one that doesn't is a click
/// on a line.
final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    /// Set by the window controller from the settings.
    var seekEnabled = false
    /// Where a click landed, in the view's own coordinates with the origin at the top left.
    var onClick: ((CGPoint) -> Void)?

    override var mouseDownCanMoveWindow: Bool { !seekEnabled }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard seekEnabled, let window else {
            super.mouseDown(with: event)
            return
        }
        let raw = convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: raw.x, y: isFlipped ? raw.y : bounds.height - raw.y)
        guard window.isMovableByWindowBackground else {
            // Locked in place: there is nothing to drag, so the press is the click.
            onClick?(point)
            return
        }
        let before = window.frame.origin
        window.performDrag(with: event)
        let after = window.frame.origin
        if hypot(after.x - before.x, after.y - before.y) < 3 {
            window.setFrameOrigin(before)
            onClick?(point)
        }
    }
}

@MainActor
final class OverlayWindowController: NSObject {
    private let panel: OverlayPanel
    private let chrome = EditChromeView()
    private let controller: LyricsController
    private let store: PreferencesStore
    private let editor: LayoutEditor
    private var palette: EditPaletteController?
    private var cancellables = Set<AnyCancellable>()
    private var applyingFrame = false
    private var interacting = false
    private var isShown = false
    /// The Mac is locked and the person asked for lines on the lock screen.
    private var overLockScreen = false
    private var isEditing = false
    private var demoBeforeEditing = false
    private var shadowTask: Task<Void, Never>?
    private let hitMap = LineHitMap()
    private var hosting: DraggableHostingView<OverlayView>?

    /// The floating window itself (used by the screenshot runner).
    var window: NSWindow { panel }

    /// Lines for the diagnostics report: where the window is and whether it can be seen.
    func diagnosticLines() -> [String] {
        let p = store.prefs
        let f = panel.frame
        let level = panel.level.rawValue
        let onScreen = panel.isVisible ? (WindowProbe.isOnScreen(panel) ? "yes" : "NO") : "not shown"
        return [
            "Floating window: \(isShown ? "showing" : "hidden"), \(Int(f.width)) x \(Int(f.height)) at \(Int(f.origin.x)), \(Int(f.origin.y)), level \(level), drawn by the system: \(onScreen)",
            "Floating window settings: over full-screen apps \(p.showOverFullscreen ? "on" : "off"), anchor \(p.anchor.rawValue)",
        ]
    }
    var paletteWindow: NSWindow? { palette?.window }

    init(controller: LyricsController, store: PreferencesStore, editor: LayoutEditor) {
        self.controller = controller
        self.store = store
        self.editor = editor

        panel = OverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 170),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The system draws the shadow from the window's own shape (see applyWindowSettings).
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none

        // The lyrics fill the window, so resizing the window resizes the lyrics area.
        let container = NSView(frame: NSRect(origin: .zero, size: panel.frame.size))
        let hosting = DraggableHostingView(rootView: OverlayView(controller: controller, store: store, hitMap: hitMap))
        self.hosting = hosting
        hosting.onClick = { [weak self] point in
            guard let self, let index = self.hitMap.line(at: point) else { return }
            self.controller.seekToLine(index)
        }
        hosting.sizingOptions = []
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        chrome.frame = container.bounds
        chrome.autoresizingMask = [.width, .height]
        chrome.isHidden = true
        chrome.onInteraction = { [weak self] active in
            self?.interacting = active
            if !active { self?.commitFrame() }
        }
        container.addSubview(hosting)
        container.addSubview(chrome)
        panel.contentView = container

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

        editor.$isEditing
            .removeDuplicates()
            .sink { [weak self] editing in
                Task { [weak self] in self?.setEditing(editing) }
            }
            .store(in: &cancellables)

        // Remember where the user dragged the window to.
        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification, object: panel)
            .filter { [weak self] _ in !(self?.applyingFrame ?? true) }
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.interacting else { return }
                self.commitFrame(includeSize: false)
            }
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

    // MARK: Edit mode

    private func setEditing(_ editing: Bool) {
        guard editing != isEditing else { return }
        isEditing = editing

        if editing {
            // Show sample lyrics so there's always something to size the box around.
            demoBeforeEditing = controller.demoMode
            controller.setDemo(true)
            chrome.cornerRadius = store.prefs.showBackground ? store.prefs.cornerRadius : 14
            chrome.isHidden = false
            chrome.window?.invalidateCursorRects(for: chrome)
            applyWindowSettings(store.prefs)
            updateVisibility()

            let palette = EditPaletteController(
                store: store,
                overlay: panel,
                onResetSize: { [weak self] in self?.resetSize() },
                onDone: { [weak self] in self?.editor.end() }
            )
            self.palette = palette
            palette.show()
        } else {
            palette?.close()
            palette = nil
            chrome.isHidden = true
            commitFrame()
            if !demoBeforeEditing { controller.setDemo(false) }
            applyWindowSettings(store.prefs)
            updateVisibility()
        }
    }

    private func resetSize() {
        var p = store.prefs
        p.overlayWidth = 760
        p.overlayHeight = 180
        store.prefs = p
    }

    // MARK: Visibility

    private func updateVisibility() {
        let visible = isEditing || controller.shouldShowOverlay(prefs: store.prefs)
        guard visible != isShown else { return }
        isShown = visible

        if visible {
            applyWindowSettings(store.prefs)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                panel.animator().alphaValue = isEditing ? 1 : store.prefs.overlayOpacity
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

    /// Raises the window above the lock screen while the Mac is locked, and puts it back after.
    func setOverLockScreen(_ on: Bool) {
        guard on != overLockScreen else { return }
        overLockScreen = on
        applyWindowSettings(store.prefs)
        if isShown { panel.orderFrontRegardless() }
    }

    // MARK: Window attributes and placement

    private func applyWindowSettings(_ p: Preferences) {
        panel.level = overLockScreen ? .aboveLockScreen : (p.showOverFullscreen ? .lyricsOverFullscreen : .floating)
        panel.collectionBehavior = .lyricPanel(overFullscreen: p.showOverFullscreen || overLockScreen)

        // A soft system shadow lifts the glass off whatever is behind it. With no background
        // there is no shape to shadow, and the lyrics sit directly on the desktop.
        let wantsShadow = p.showBackground
        if panel.hasShadow != wantsShadow { panel.hasShadow = wantsShadow }
        shadowTask?.cancel()
        shadowTask = Task { [weak self] in
            // The shadow follows what is drawn, so refresh it once the new look has been drawn.
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            self?.panel.invalidateShadow()
        }

        // While editing, the window always takes the mouse, whatever click-through says.
        panel.ignoresMouseEvents = p.clickThrough && !isEditing
        panel.isMovableByWindowBackground = !(p.lockPosition || p.clickThrough)
        // Clicking a line jumps the song there, but never while the layout is being edited.
        hosting?.seekEnabled = p.clickToSeek && !p.clickThrough && !isEditing
        if isShown { panel.alphaValue = isEditing ? 1 : p.overlayOpacity }

        // Leave the frame alone while the user is dragging an edge.
        guard !interacting else { return }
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

    /// Saves where the window is (and, after a resize, how big it is) as the
    /// new custom layout.
    private func commitFrame(includeSize: Bool = true) {
        let frame = panel.frame
        var p = store.prefs
        let sizeChanged = includeSize && (abs(p.overlayWidth - frame.width) > 0.5 || abs(p.overlayHeight - frame.height) > 0.5)
        let moved = p.anchor != .custom || p.customX != frame.origin.x || p.customY != frame.origin.y
        guard sizeChanged || moved else { return }

        if sizeChanged {
            p.overlayWidth = frame.width.rounded()
            p.overlayHeight = frame.height.rounded()
        }
        if moved {
            p.anchor = .custom
            p.customX = frame.origin.x
            p.customY = frame.origin.y
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) }),
               screen != NSScreen.screens.first {
                p.displayName = screen.localizedName
            } else if p.displayName != "" {
                p.displayName = NSScreen.screens.first?.localizedName ?? ""
            }
        }
        store.prefs = p
    }
}
