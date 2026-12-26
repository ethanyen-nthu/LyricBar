// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import Combine
import LyricBarCore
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

/// Where the camera notch is within the bar, so the lines can sit on either side of it.
@MainActor
final class TopBarLayout: ObservableObject {
    /// Width of the part left of the notch (half the bar when there is no notch).
    @Published var leftWidth: CGFloat = 0
    /// Width of the notch itself; 0 on a Mac without one.
    @Published var gap: CGFloat = 0
    @Published var hasNotch = false
    /// Height of the bar in points.
    @Published var height: CGFloat = 32
    /// What the menu bar's icons leave free on the right of the notch.
    @Published var rightRoom: CGFloat = .infinity

    var metrics: TopBarMetrics {
        TopBarMetrics(leftWidth: leftWidth, gap: gap, hasNotch: hasNotch, height: height, rightRoom: rightRoom)
    }
}

/// Where things sit inside the bar. The preview in Settings makes its own.
struct TopBarMetrics: Equatable {
    var leftWidth: CGFloat
    var gap: CGFloat
    var hasNotch: Bool
    var height: CGFloat
    var rightRoom: CGFloat = .infinity
}

/// The band at the top of the screen: the current line on the left of the notch, the next
/// line on the right of it. It is click-through, so it never gets in the way, and it steps
/// aside when the pointer reaches the top edge so the real menu bar can slide down.
@MainActor
final class TopBarController: NSObject {
    private let panel: TopBarPanel
    private let controller: LyricsController
    private let store: PreferencesStore
    private var cancellables = Set<AnyCancellable>()
    private var timer: Timer?
    private var timerInterval: TimeInterval = 0
    private var probeScreen: NSScreen?
    private var activeScreenCache: (time: TimeInterval, screen: NSScreen?) = (0, nil)
    private var isShown = false
    /// True while the bar sits in the system layer (see LockScreenSpace) instead of an ordinary window level.
    private(set) var inSystemLayer = false
    /// The Mac is locked: the bar stays out of the way of the lock screen.
    private var screenLocked = false
    /// True while the full-screen lyrics are open: the bar would only say again what they show.
    var fullScreenShowing: () -> Bool = { false }
    private var pointerAtTop = false
    private var lastWanted = false
    private let layoutModel = TopBarLayout()
    private let onScreen = WindowShown()
    private var probe: (time: TimeInterval, reading: MenuBarReading) = (0, .unchecked)
    private var roomTime: TimeInterval = 0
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
        panel.level = .lyricsOverFullscreen
        panel.collectionBehavior = .lyricPanel(overFullscreen: true)

        let hosting = FlatHostingView(rootView: WhileShown(window: onScreen, content: TopBarView(controller: controller, store: store, layout: layoutModel)))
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
            lastWanted = false
            controller.setTopBarActive(false)
            setShown(false)
            return
        }
        startTimer()

        let wasAtTop = pointerAtTop
        let atTop = p.topBarHideOnHover ? updatePointerAtTop(on: screen, within: islandSpan(p)) : false
        if !p.topBarHideOnHover { pointerAtTop = false }

        let hasContent = controller.demoMode || controller.hasSomethingToShow(prefs: p)
        // Looking at the menu bar costs a window-list read, so it is made only when its
        // answer decides something.
        var hidden: Bool?
        var menuText = "not checked"
        if atTop {
            // Pointing at the top slides the menu bar down, which would fool the check.
            menuText = "not checked while the pointer is at the top"
        } else if hasContent && p.topBarOnlyWhenMenuBarHidden {
            let reading = menuBarHidden(on: screen)
            hidden = reading
            menuText = reading ? "hidden" : "showing"
        }
        let outcome = TopBarDecision.decide(
            hasContent: hasContent,
            onlyWhenMenuBarHidden: p.topBarOnlyWhenMenuBarHidden,
            menuBarHidden: hidden,
            pointerAtTop: atTop,
            previouslyWanted: lastWanted
        )
        if !atTop { lastWanted = outcome.wanted }
        setTimerInterval(TopBarDecision.pollInterval(hasContent: hasContent))
        // The floating lyrics step aside while the top bar is the one in use, and stay
        // aside while the pointer is only passing the top edge.
        controller.setTopBarActive(outcome.wanted)
        let fullScreenOpen = fullScreenShowing()
        let visible = outcome.visible && !screenLocked && !fullScreenOpen

        decision = "lyrics to show: \(hasContent ? "yes" : "no"), menu bar: \(menuText), pointer: \(atTop ? "at the top" : "away"), so \(visible ? "show" : (screenLocked ? "hide (the Mac is locked)" : (fullScreenOpen ? "hide (the full-screen lyrics are open)" : "hide")))"
        if !wasAtTop && !atTop {
            awayDecision = decision
            awayReading = probe.reading
        }
        layout(on: screen, p: p)
        setShown(visible)
    }

    private func startTimer() {
        guard timer == nil else { return }
        scheduleTimer(every: TopBarDecision.pollInterval(hasContent: true))
    }

    /// The pointer and the full-screen state don't send notifications we can use, so the
    /// bar looks at the screen on a timer; the pace drops while there is nothing to show.
    private func scheduleTimer(every interval: TimeInterval) {
        timer?.invalidate()
        timerInterval = interval
        let t = Timer(timeInterval: interval, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        t.tolerance = interval / 4
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func setTimerInterval(_ interval: TimeInterval) {
        guard timer != nil, abs(interval - timerInterval) > 0.01 else { return }
        scheduleTimer(every: interval)
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        timerInterval = 0
    }

    @objc private func tick() { refresh() }

    private func menuBarHidden(on screen: NSScreen) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        // A reading belongs to one display; start over when the bar moves to another.
        if probeScreen !== screen {
            probeScreen = screen
            probe = (0, .unchecked)
        }
        if now - probe.time > 0.4 {
            probe = (now, MenuBarProbe.read(on: screen))
        }
        return probe.reading.hidden
    }

    /// True while the pointer is at the very top of the screen (to reveal the menu bar)
    /// and until it has moved clearly below it, so the lyrics don't flicker back.
    private func updatePointerAtTop(on screen: NSScreen, within span: ClosedRange<CGFloat>?) -> Bool {
        let mouse = NSEvent.mouseLocation
        let frame = screen.frame
        let onScreen = mouse.x >= frame.minX && mouse.x <= frame.maxX && mouse.y >= frame.minY && mouse.y <= frame.maxY + 1
        let fromTop = max(0, frame.maxY - mouse.y)
        let release = barHeight(on: screen) + 12
        let near = span?.contains(mouse.x - frame.minX) ?? true
        pointerAtTop = onScreen && near && fromTop <= (pointerAtTop ? release : 3)
        return pointerAtTop
    }

    /// Where the island is over the menu bar, from the left of the screen. Nil for the strip, and in full-screen apps, where
    /// pointing anywhere at the top brings the menu bar down.
    private func islandSpan(_ p: Preferences) -> ClosedRange<CGFloat>? {
        guard p.topBarStyle == .island, !p.topBarOnlyWhenMenuBarHidden else { return nil }
        let shape = IslandBar(p: p, pieces: controller.islandPieces, metrics: layoutModel.metrics, cover: controller.artwork).shape
        return (shape.middle - shape.gap / 2 - shape.left)...(shape.middle + shape.gap / 2 + shape.right)
    }

    /// The free space between the notch and the first menu bar icon. The icons are windows of their own, one level above the menu bar.
    private func measureRightRoom(on screen: NSScreen, from notchRight: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - roomTime > 2, let primary = NSScreen.screens.first,
              let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return }
        roomTime = now
        let level = Int(CGWindowLevelForKey(.statusWindow)), top = primary.frame.height - screen.frame.maxY
        var first = CGFloat.infinity
        for info in infos {
            guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == level,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary),
                  abs(bounds.minY - top) < 12, bounds.height < 60, bounds.width < 400, bounds.width > 4 else { continue }
            let x = bounds.minX - screen.frame.minX
            if x >= notchRight, x < screen.frame.width { first = min(first, x) }
        }
        // A step at a time, so that a clock that changes its width does not move the island.
        let room = first == .infinity ? first : ((first - notchRight - 44) / 20).rounded(.down) * 20
        if layoutModel.rightRoom != room { layoutModel.rightRoom = room }
    }

    // MARK: Placement

    /// The screen with the window of the app in front, for people with more than one display.
    /// LyricBar's own windows don't count (Settings in front says nothing about where the
    /// person is working), so the last answer stands then.
    private func screenOfFrontApp() -> NSScreen? {
        let now = ProcessInfo.processInfo.systemUptime
        if now - activeScreenCache.time < 0.5 { return activeScreenCache.screen }
        var found = activeScreenCache.screen
        if let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
           let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
           let primary = NSScreen.screens.first {
            // The list is front to back, so the first ordinary window of the app is its top one.
            for info in infos {
                guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.processIdentifier,
                      (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                      let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                      let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary),
                      bounds.width >= 100, bounds.height >= 100
                else { continue }
                // Window bounds count down from the top of the main display; screens count up from the bottom.
                let centre = CGPoint(x: bounds.midX, y: primary.frame.height - bounds.midY)
                if let screen = NSScreen.screens.first(where: { $0.frame.contains(centre) }) { found = screen }
                break
            }
        }
        activeScreenCache = (now, found)
        return found
    }

    private func targetScreen(_ p: Preferences) -> NSScreen? {
        if p.topBarFollowsActiveDisplay, NSScreen.screens.count > 1, let active = screenOfFrontApp() {
            return active
        }
        if !p.displayName.isEmpty, let match = NSScreen.screens.first(where: { $0.localizedName == p.displayName }) {
            return match
        }
        return NSScreen.screens.first
    }

    private func barHeight(on screen: NSScreen) -> CGFloat {
        max(NSStatusBar.system.thickness, screen.safeAreaInsets.top)
    }

    /// Across the whole top edge, split at the camera notch if there is one.
    private func layout(on screen: NSScreen, p: Preferences) {
        let height = barHeight(on: screen)
        let frame = screen.frame
        let rect = NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
        if !NSEqualRects(rect, panel.frame) {
            panel.setFrame(rect, display: true)
        }

        var left = frame.width / 2
        var gap: CGFloat = 0
        var hasNotch = false
        if screen.safeAreaInsets.top > 0,
           let leftArea = screen.auxiliaryTopLeftArea,
           let rightArea = screen.auxiliaryTopRightArea {
            left = leftArea.maxX - frame.minX
            gap = max(0, rightArea.minX - leftArea.maxX)
            hasNotch = true
        }
        if layoutModel.leftWidth != left { layoutModel.leftWidth = left }
        if layoutModel.gap != gap { layoutModel.gap = gap }
        if layoutModel.hasNotch != hasNotch { layoutModel.hasNotch = hasNotch }
        if layoutModel.height != height { layoutModel.height = height }
        if p.topBarStyle == .island, !p.topBarOnlyWhenMenuBarHidden, isShown {
            measureRightRoom(on: screen, from: left + gap)
        } else if layoutModel.rightRoom != .infinity {
            layoutModel.rightRoom = .infinity
        }
    }

    // MARK: Diagnostics

    /// A short look at what the bar decided, for the full-screen log.
    var statusSummary: String {
        "top bar \(isShown ? "showing" : "hidden") in \(inSystemLayer ? "the system layer" : "an ordinary window level") (\(decision)); menu bar check: \(probe.reading.summary)"
    }

    /// The Mac locked or unlocked. The bar is not meant for the lock screen, so it steps out of the way.
    func setScreenLocked(_ locked: Bool) {
        guard locked != screenLocked else { return }
        screenLocked = locked
        refresh()
    }

    func diagnosticLines() -> [String] {
        let p = store.prefs
        var first = "Top bar: \(p.showTopBar ? (p.topBarStyle == .island ? "on, as an island" : "on") : "off")"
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
        let drawn = panel.isVisible ? (WindowProbe.isOnScreen(panel) ? "yes" : "NO") : "not shown"
        out.append("Top bar window: \(Int(f.width)) x \(Int(f.height)) at \(Int(f.origin.x)), \(Int(f.origin.y)), ordered in: \(panel.isVisible ? "yes" : "no"), drawn by the system: \(drawn), alpha \(alpha), level \(panel.level.rawValue)")
        let layerText = inSystemLayer ? "the system layer above every Space, full-screen ones included" : "an ordinary window level"
        out.append("Top bar layer: \(layerText); layer status: \(LockScreenSpace.shared.status)")
        out.append("Top bar covers the menu bar: \(isShown && !p.topBarOnlyWhenMenuBarHidden ? "yes, it is set to Always" : (isShown ? "only while the menu bar is hidden" : "not right now"))")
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

    /// Where the window lives. An ordinary window can only be drawn in a full-screen app's Space if
    /// macOS agrees, and on some versions it doesn't, which leaves the notch band black. The system layer
    /// (the same one the lock-screen lyrics use) is a space of its own above all the others, so no
    /// Space can leave the bar out. If that layer can't be made, the bar is an ordinary window as before.
    private func placeWindow() {
        panel.collectionBehavior = .lyricPanel(overFullscreen: true)
        if LockScreenSpace.shared.add(panel) {
            panel.level = .inLockScreenSpace
            inSystemLayer = true
        } else {
            panel.level = .lyricsOverFullscreen
            inSystemLayer = false
        }
    }

    private func setShown(_ visible: Bool) {
        guard visible != isShown else { return }
        isShown = visible

        if visible {
            onScreen.isShown = true
            // Say again where this window may go, in case something changed it, then order it in.
            placeWindow()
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
                self.onScreen.isShown = false
            }
        }
    }
}

// MARK: - The content

/// What the real bar shows: the current line, the next one and where the notch is.
struct TopBarView: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore
    @ObservedObject var layout: TopBarLayout

    var body: some View {
        let p = store.prefs
        Group {
            if p.topBarStyle == .island {
                IslandBar(p: p, pieces: controller.islandPieces, metrics: layout.metrics, cover: controller.artwork,
                          progress: p.topBarWordMode == .off ? nil : controller.topBarProgress(), wait: controller.islandWait())
            } else {
                strip(p)
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Lyrics"))
        .accessibilityValue(controller.currentText ?? controller.placeholder ?? "")
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func strip(_ p: Preferences) -> some View {
        let current = controller.currentText ?? controller.placeholder ?? ""
        let next = p.topBarShowNext ? (controller.nextText ?? "") : ""
        let pair = (p.topBarShowNext && p.topBarAlternate) ? controller.linePair : nil
        let progress = p.topBarWordMode == .off ? nil : controller.topBarProgress()

        return TopBarBar(p: p, current: current, next: next, pair: pair, metrics: layout.metrics, progress: progress)
    }
}

/// How far through the current line the song is, for the word-by-word options.
struct TopBarProgress {
    var isPlaying: Bool
    /// The line's number in the song, for the diagnostics. 0 for the sample line in Settings.
    var lineNumber = 0
    /// 0 to 1, asked for as often as the bar redraws.
    var fraction: () -> Double
    /// Seconds since the line's own time, for the diagnostics.
    var secondsIn: () -> Double = { 0 }
}

/// The bar itself, drawn the same way in the real window and in the preview in Settings.
struct TopBarBar: View {
    let p: Preferences
    let current: String
    let next: String
    let pair: LinePair?
    let metrics: TopBarMetrics
    /// Set when the line being sung can be shown word by word.
    var progress: TopBarProgress? = nil

    var body: some View {
        ZStack {
            if p.topBarShowBackground {
                p.topBarBackgroundColor.color
            }
            content
        }
        .animation(Animation.lbReduced(.easeInOut(duration: 0.22)), value: current)
        .animation(Animation.lbReduced(.easeInOut(duration: 0.22)), value: next)
        .animation(Animation.lbReduced(.easeInOut(duration: 0.22)), value: pair)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    @ViewBuilder
    private var content: some View {
        let bright = p.topBarTextColor.color
        let dim = p.topBarNextColor.color
        if let pair {
            // Each line keeps its side. Only the bright one changes, so nothing has to be
            // found again by eye.
            HStack(spacing: 0) {
                line(pair.left, color: pair.focus == .left ? bright : dim, alignment: .trailing,
                     sung: pair.focus == .left)
                    .frame(width: metrics.leftWidth)
                Color.clear.frame(width: metrics.gap)
                line(pair.right, color: pair.focus == .right ? bright : dim, alignment: .leading,
                     sung: pair.focus == .right)
                    .frame(maxWidth: .infinity)
            }
        } else if p.topBarShowNext || metrics.hasNotch {
            // The current line ends at the notch and the next one starts at it, so the
            // eye only has to jump across the notch, not across the screen.
            HStack(spacing: 0) {
                line(current, color: bright, alignment: .trailing, sung: true)
                    .frame(width: metrics.leftWidth)
                Color.clear.frame(width: metrics.gap)
                line(next, color: dim, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
        } else {
            line(current, color: bright, alignment: .center, sung: true)
        }
    }

    /// `sung` is true for the line that is being sung now, the only one shown word by word.
    private func line(_ text: String, color: Color, alignment: Alignment, sung: Bool = false) -> some View {
        let shown = text.isEmpty ? " " : text
        let size = CGFloat(p.topBarFontSize)
        let romanized = romanization(of: text, size: size)
        let shadowOpacity: Double = p.textShadow ? (p.topBarShowBackground ? 0.0 : 0.6) : 0

        return ZStack(alignment: alignment) {
            Color.clear
            VStack(alignment: alignment.horizontal, spacing: 0) {
                lyricText(shown, color: color, sung: sung)
                    .font(font(size: size))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let romanized {
                    Text(romanized)
                        .font(font(size: size * 0.6, weight: .regular))
                        .foregroundStyle(color.opacity(0.75))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .padding(.horizontal, 14)
            .shadow(color: .black.opacity(shadowOpacity), radius: 3, x: 0, y: 1)
            .id(text)
            .transition(.opacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    /// The words of a line, plain, or lit one by one as the song reaches them.
    @ViewBuilder
    private func lyricText(_ text: String, color: Color, sung: Bool) -> some View {
        if sung, p.topBarWordMode != .off, let progress {
            TopBarWords(text: text, color: color, mode: p.topBarWordMode, progress: progress)
        } else {
            Text(text).foregroundStyle(color)
        }
    }

    /// A Latin line under non-Latin lyrics, when the person turned that on and the bar is
    /// tall enough to hold two lines.
    private func romanization(of text: String, size: CGFloat) -> String? {
        guard p.showRomanization, !text.isEmpty else { return nil }
        let needed = size * 1.2 + size * 0.6 * 1.2 + 3
        guard metrics.height >= needed else { return nil }
        return Romanizer.romanize(text)
    }

    private func font(size: CGFloat, weight: FontWeightChoice? = nil) -> Font {
        let family = p.topBarOwnFont ? p.topBarFontFamily : p.fontFamily
        let design = p.topBarOwnFont ? p.topBarFontDesign : p.fontDesign
        let w = (weight ?? (p.topBarOwnFont ? p.topBarFontWeight : p.fontWeight)).weight
        if family == "System" {
            return .system(size: size, weight: w, design: design.design)
        }
        return Font.custom(family, size: size).weight(w)
    }
}

/// The line being sung, drawn word by word. It runs on its own 20 Hz timer instead of SwiftUI's
/// timeline: the bar's window is never the one in front, and a plain timer keeps the words
/// moving at a steady pace there. Words not sung yet keep their room, so the line doesn't
/// shift while it fills.
struct TopBarWords: View {
    let text: String
    let color: Color
    let mode: TopBarWordMode
    let progress: TopBarProgress
    /// Which window the log line names.
    var label = "top bar"

    /// How many words are lit: the only thing that changes what is drawn, so nothing is redrawn in between.
    @State private var lit: Int
    // Kept in State so a redraw of the bar doesn't swap in a new timer and restart its wait.
    @State private var ticker = Timer.publish(every: 0.05, tolerance: 0.01, on: .main, in: .common).autoconnect()

    init(text: String, color: Color, mode: TopBarWordMode, progress: TopBarProgress, label: String = "top bar") {
        self.text = text
        self.color = color
        self.mode = mode
        self.progress = progress
        self.label = label
        _lit = State(initialValue: LineMeter.of(text).lit(progress.fraction()))
    }

    var body: some View {
        content
            .onAppear {
                guard progress.lineNumber > 0 else { return }
                // A line drawn on time is the normal case and would fill the list of recent events.
                guard abs(progress.secondsIn()) >= 0.25 else { return }
                EventLog.shared.note(String(format: "%@: line %ld drawn %.2f s after its time", label, progress.lineNumber, progress.secondsIn()))
            }
            .onReceive(ticker) { _ in
                guard progress.isPlaying else { return }
                let now = LineMeter.of(text).lit(progress.fraction())
                if now != lit { lit = now }
            }
            .onChange(of: progress.isPlaying) { _ in lit = LineMeter.of(text).lit(progress.fraction()) }
    }

    private var content: Text {
        let tokens = LineMeter.of(text).tokens
        let unsung = mode == .reveal ? Color.clear : color.opacity(0.4)
        var result = Text("")
        for (i, token) in tokens.enumerated() {
            result = result + Text(token).foregroundColor(i < lit ? color : unsung)
        }
        return result
    }
}
