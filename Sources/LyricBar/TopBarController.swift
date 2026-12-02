import AppKit
import Combine
import SwiftUI

// MARK: - Is the menu bar on screen?

/// What the last look at the menu bar found.
struct MenuBarReading {
    var hidden: Bool
    var summary: String

    static let unchecked = MenuBarReading(hidden: false, summary: "not checked yet")
}

/// Answers one question: is the system menu bar showing on a display right now? It is
/// not in full-screen apps, or when "Automatically hide and show the menu bar" is on.
/// Two things are checked, and either one saying "hidden" is enough:
/// - the Window Server keeps a window for the menu bar at the menu level; when that
///   window isn't on screen, the top of the display is free;
/// - the screen's usable area reaches the very top edge, which is true only when no
///   menu bar is taking up room there.
enum MenuBarProbe {
    static func read(on screen: NSScreen) -> MenuBarReading {
        let gap = screen.frame.maxY - screen.visibleFrame.maxY
        let gapText = "usable area starts \(Int(gap)) pt below the top"

        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else {
            return MenuBarReading(hidden: gap < 1, summary: "window list unavailable, \(gapText)")
        }

        let display = CGDisplayBounds(CGDirectDisplayID(number.uint32Value))
        let menuLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        var sawWindowServer = false
        var found = false
        var seen: [String] = []

        for info in infos {
            guard (info[kCGWindowOwnerName as String] as? String) == "Window Server" else { continue }
            sawWindowServer = true
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue
            guard layer == menuLevel,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary)
            else { continue }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            seen.append("\(Int(bounds.minX)),\(Int(bounds.minY)) \(Int(bounds.width))x\(Int(bounds.height)) alpha \(String(format: "%.1f", alpha))")
            let onThisDisplay = abs(bounds.minY - display.minY) < 2
                && bounds.minX < display.maxX && bounds.maxX > display.minX
                && bounds.width >= display.width - 2
                && bounds.height < 90
            if onThisDisplay && alpha > 0.05 { found = true }
        }

        // If the window list shows nothing from the Window Server at all, it can't be
        // trusted; assume the menu bar is there rather than cover it.
        let windowSaysHidden = sawWindowServer && !found
        let windows = seen.isEmpty ? "no menu bar window" : "menu bar window at " + seen.joined(separator: " | ")
        let summary = "\(windows), \(gapText), \(sawWindowServer ? "window list ok" : "window list empty")"
        return MenuBarReading(hidden: windowSaysHidden || gap < 1, summary: summary)
    }
}

// MARK: - The window

/// A panel that is allowed to sit in the menu bar band, which AppKit otherwise nudges
/// windows out of.
final class TopBarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// On a Mac with a camera notch, a view that overlaps the notch band is told that band
/// is "unsafe", and SwiftUI shrinks its content to nothing. This view is always safe.
final class FlatHostingView<Content: View>: NSHostingView<Content> {
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
    override var safeAreaRect: NSRect { bounds }
}

/// One line of lyrics in the band at the top of the screen. It is click-through, so it
/// never gets in the way, and it steps aside when the pointer reaches the top edge so
/// the real menu bar can slide down.
@MainActor
final class TopBarController: NSObject {
    private let panel: TopBarPanel
    private let controller: LyricsController
    private let store: PreferencesStore
    private var cancellables = Set<AnyCancellable>()
    private var timer: Timer?
    private var isShown = false
    private var pointerAtTop = false
    private var probe: (time: TimeInterval, reading: MenuBarReading) = (0, .unchecked)
    // What the last look found while the pointer was away from the top edge. Reaching
    // for the menu bar icon moves the pointer up, which changes the picture.
    private var decision = "not decided yet"
    private var awayDecision = "not decided yet"
    private var awayReading = MenuBarReading.unchecked

    var window: NSWindow { panel }

    init(controller: LyricsController, store: PreferencesStore) {
        self.controller = controller
        self.store = store

        panel = TopBarPanel(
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
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let hosting = FlatHostingView(rootView: TopBarView(controller: controller, store: store))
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

        let wasAtTop = pointerAtTop
        let hasContent = controller.demoMode || controller.hasSomethingToShow(prefs: p)
        var visible = hasContent
        var menuText = "not checked"
        var pointerText = "not checked"

        if hasContent && p.topBarOnlyWhenMenuBarHidden {
            let hidden = menuBarHidden(on: screen)
            menuText = hidden ? "hidden" : "showing"
            visible = visible && hidden
        }
        if p.topBarHideOnHover {
            let atTop = updatePointerAtTop(on: screen)
            pointerText = atTop ? "at the top" : "away"
            visible = visible && !atTop
        }

        decision = "lyrics to show: \(hasContent ? "yes" : "no"), menu bar: \(menuText), pointer: \(pointerText), so \(visible ? "show" : "hide")"
        if !wasAtTop && !pointerAtTop {
            awayDecision = decision
            awayReading = probe.reading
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
            probe = (now, MenuBarProbe.read(on: screen))
        }
        return probe.reading.hidden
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

    // MARK: Diagnostics

    func diagnosticLines() -> [String] {
        let p = store.prefs
        var first = "Top bar: \(p.showTopBar ? "on" : "off")"
        if p.showTopBar {
            let onlyHidden = p.topBarOnlyWhenMenuBarHidden ? "yes" : "no"
            let onHover = p.topBarHideOnHover ? "yes" : "no"
            first += " (only when menu bar hidden: \(onlyHidden), step aside on hover: \(onHover))"
        }
        var out = [first]
        guard p.showTopBar else { return out }

        let f = panel.frame
        let alpha = String(format: "%.1f", panel.alphaValue)
        out.append("Top bar now: \(isShown ? "showing" : "hidden"); when the pointer was last away from the top: \(awayDecision)")
        out.append("Top bar window: \(Int(f.width)) x \(Int(f.height)) at \(Int(f.origin.x)), \(Int(f.origin.y)), on screen: \(panel.isVisible ? "yes" : "no"), alpha \(alpha), level \(panel.level.rawValue)")
        if let screen = targetScreen(p) {
            let sf = screen.frame
            out.append("Top bar screen: \(Int(sf.width)) x \(Int(sf.height)), notch band \(Int(screen.safeAreaInsets.top)) pt, left of notch \(sizeText(screen.auxiliaryTopLeftArea)), right of notch \(sizeText(screen.auxiliaryTopRightArea))")
        }
        out.append("Menu bar check: \(awayReading.summary)")
        return out
    }

    private func sizeText(_ rect: NSRect?) -> String {
        guard let rect else { return "none" }
        return "\(Int(rect.width)) x \(Int(rect.height))"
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
        .ignoresSafeArea()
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
