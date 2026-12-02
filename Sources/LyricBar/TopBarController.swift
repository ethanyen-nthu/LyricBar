import AppKit
import Combine
import SwiftUI

// MARK: - Is the menu bar on screen?

/// Answers one question: is the system menu bar showing on a display right now? It is
/// not in full-screen apps, or when "Automatically hide and show the menu bar" is on.
/// The Window Server keeps a window for it at the menu level; when that window is
/// not on screen, the top of the display is free.
enum MenuBarProbe {
    static func isHidden(on screen: NSScreen) -> Bool {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return false }

        let display = CGDisplayBounds(CGDirectDisplayID(number.uint32Value))
        let menuLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        var sawWindowServer = false

        for info in infos {
            guard (info[kCGWindowOwnerName as String] as? String) == "Window Server" else { continue }
            sawWindowServer = true
            guard (info[kCGWindowLayer as String] as? Int) == menuLevel,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary)
            else { continue }
            let onThisDisplay = abs(bounds.minY - display.minY) < 2
                && bounds.minX < display.maxX && bounds.maxX > display.minX
                && bounds.width >= display.width - 2
                && bounds.height < 90
            if onThisDisplay { return false }
        }
        // If the window list shows nothing from the Window Server at all, it can't be
        // trusted; assume the menu bar is there rather than cover it.
        return sawWindowServer
    }
}

// MARK: - The window

/// One line of lyrics in the band at the top of the screen. It is click-through, so it
/// never gets in the way, and it steps aside when the pointer reaches the top edge so
/// the real menu bar can slide down.
@MainActor
final class TopBarController: NSObject {
    private let panel: OverlayPanel
    private let controller: LyricsController
    private let store: PreferencesStore
    private var cancellables = Set<AnyCancellable>()
    private var timer: Timer?
    private var isShown = false
    private var pointerAtTop = false
    private var probe: (time: TimeInterval, hidden: Bool) = (0, false)

    var window: NSWindow { panel }

    init(controller: LyricsController, store: PreferencesStore) {
        self.controller = controller
        self.store = store

        panel = OverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 24),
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
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let hosting = NSHostingView(rootView: TopBarView(controller: controller, store: store))
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: panel.frame.size)
        hosting.autoresizingMask = [.width, .height]
        let container = NSView(frame: hosting.frame)
        container.addSubview(hosting)
        panel.contentView = container

        // objectWillChange fires before the value changes, so look again on the next turn.
        controller.objectWillChange
            .merge(with: store.objectWillChange)
            .sink { [weak self] _ in
                Task { [weak self] in self?.refresh() }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        refresh()
    }

    // MARK: Deciding when to show

    private func refresh() {
        let p = store.prefs
        guard p.showTopBar, let screen = targetScreen(p) else {
            stopTimer()
            setShown(false)
            return
        }
        startTimer()

        var visible = controller.demoMode || controller.hasSomethingToShow(prefs: p)
        if visible && p.topBarOnlyWhenMenuBarHidden {
            visible = menuBarHidden(on: screen)
        }
        if visible && p.topBarHideOnHover {
            visible = !updatePointerAtTop(on: screen)
        }
        layout(on: screen)
        setShown(visible)
    }

    private func startTimer() {
        guard timer == nil else { return }
        // The pointer and the full-screen state don't send notifications we can use.
        let t = Timer(timeInterval: 0.12, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        t.tolerance = 0.03
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    @objc private func tick() { refresh() }

    private func menuBarHidden(on screen: NSScreen) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if now - probe.time > 0.4 {
            probe = (now, MenuBarProbe.isHidden(on: screen))
        }
        return probe.hidden
    }

    /// True while the pointer is at the very top of the screen (to reveal the menu bar)
    /// and until it has moved clearly below it, so the lyrics don't flicker back.
    private func updatePointerAtTop(on screen: NSScreen) -> Bool {
        let mouse = NSEvent.mouseLocation
        let frame = screen.frame
        let onScreen = mouse.x >= frame.minX && mouse.x <= frame.maxX && mouse.y >= frame.minY && mouse.y <= frame.maxY + 1
        let fromTop = max(0, frame.maxY - mouse.y)
        let release = barHeight(on: screen) + 12
        pointerAtTop = onScreen && fromTop <= (pointerAtTop ? release : 3)
        return pointerAtTop
    }

    // MARK: Placement

    private func targetScreen(_ p: Preferences) -> NSScreen? {
        if !p.displayName.isEmpty, let match = NSScreen.screens.first(where: { $0.localizedName == p.displayName }) {
            return match
        }
        return NSScreen.screens.first
    }

    private func barHeight(on screen: NSScreen) -> CGFloat {
        max(NSStatusBar.system.thickness, screen.safeAreaInsets.top)
    }

    /// Across the whole top edge, or on a Mac with a camera notch, the wider side of it.
    private func layout(on screen: NSScreen) {
        let height = barHeight(on: screen)
        let frame = screen.frame
        var rect = NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)

        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            if left.width >= right.width {
                rect = NSRect(x: frame.minX, y: frame.maxY - height, width: left.width, height: height)
            } else {
                rect = NSRect(x: frame.maxX - right.width, y: frame.maxY - height, width: right.width, height: height)
            }
        }
        if !NSEqualRects(rect, panel.frame) {
            panel.setFrame(rect, display: true)
        }
    }

    // MARK: Showing and hiding

    private func setShown(_ visible: Bool) {
        guard visible != isShown else { return }
        isShown = visible

        if visible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                panel.animator().alphaValue = 1
            }
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 0
            }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard let self, !self.isShown else { return }
                self.panel.orderOut(nil)
            }
        }
    }
}

// MARK: - The content

struct TopBarView: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore

    var body: some View {
        let p = store.prefs
        let text = controller.currentText ?? controller.placeholder ?? ""

        ZStack {
            if p.topBarShowBackground {
                p.backgroundColor.color.opacity(0.92)
            }
            Text(text.isEmpty ? " " : text)
                .font(font(p))
                .foregroundStyle(p.activeColor.color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 14)
                .shadow(color: .black.opacity(p.topBarShowBackground ? 0 : 0.6), radius: 3, x: 0, y: 1)
                .id(text)
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.22), value: text)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private func font(_ p: Preferences) -> Font {
        let size = CGFloat(p.topBarFontSize)
        let weight = p.fontWeight.weight
        if p.fontFamily == "System" {
            return .system(size: size, weight: weight, design: p.fontDesign.design)
        }
        return Font.custom(p.fontFamily, size: size).weight(weight)
    }
}
