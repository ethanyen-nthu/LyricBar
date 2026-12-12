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
            .map { [$0.lockScreenMiddle ? 1 : 0, $0.appEnabled ? 1 : 0, $0.lockScreenMiddleHeight] }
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
        return String(format: "showing %.0f x %.0f at %.0f, %.0f (%.0f%% down the screen), level %d, drawn by the system: %@, layer above the lock screen: %@",
                      f.width, f.height, f.minX, f.minY, Double(p.lockScreenMiddleHeight) * 100, panel.level.rawValue,
                      WindowProbe.isOnScreen(panel) ? "yes" : "NO", LockScreenSpace.shared.status)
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

    /// Centred across the screen, at the chosen height from the top.
    private func frame(on screen: NSScreen) -> NSRect {
        let area = screen.frame
        let width = min(area.width - 80, max(520, area.width * 0.6))
        let height: CGFloat = 150
        let fraction = CGFloat(min(max(store.prefs.lockScreenMiddleHeight, 0.2), 0.8))
        let centre = area.maxY - area.height * fraction
        return NSRect(x: area.midX - width / 2, y: centre - height / 2, width: width, height: height)
    }

    private func show() {
        guard let screen = targetScreen() else { return }
        let target = frame(on: screen)
        if let panel {
            if panel.frame != target { panel.setFrame(target, display: true) }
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
        let host = FlatHostingView(rootView: LockLyricsView(controller: controller))
        host.frame = NSRect(origin: .zero, size: target.size)
        host.autoresizingMask = [.width, .height]
        w.contentView = host
        w.setFrame(target, display: true)
        panel = w
        // A window in the ordinary layers sits under the lock screen; this moves it above, before it is shown.
        let moved = LockScreenSpace.shared.add(w)
        w.orderFrontRegardless()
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
        w.orderOut(nil)
        w.contentView = nil
        w.close()
        EventLog.shared.note("lock screen: lyrics in the middle taken away")
    }
}

/// The two lines, white with a soft shadow so they read on any picture.
private struct LockLyricsView: View {
    @ObservedObject var controller: LyricsController

    var body: some View {
        let index = controller.currentIndex
        let current = controller.currentText ?? ""
        let nextIndex = (index ?? -1) + 1
        let next = controller.lines.indices.contains(nextIndex) ? controller.lines[nextIndex].text : ""
        VStack(spacing: 10) {
            Text(current)
                .font(.system(size: 32, weight: .semibold, design: .rounded))
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            if !next.isEmpty {
                Text(next)
                    .font(.system(size: 19, weight: .medium, design: .rounded))
                    .opacity(0.62)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 8, x: 0, y: 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(index ?? -1)
        .transition(.opacity)
        .animation(.easeOut(duration: 0.2), value: index)
    }
}
