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
            .map { [$0.lockScreenMiddle ? 1 : 0, $0.appEnabled ? 1 : 0, $0.lockScreenMiddleHeight, $0.lockScreenCover ? 1 : 0] }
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

    /// Centred across the screen, at the chosen height from the top.
    private func frame(on screen: NSScreen) -> NSRect {
        let area = screen.frame
        let width = min(area.width - 80, max(560, area.width * 0.55))
        let height: CGFloat = 360
        let fraction = CGFloat(min(max(store.prefs.lockScreenMiddleHeight, 0.2), 0.8))
        let centre = area.maxY - area.height * fraction
        return NSRect(x: area.midX - width / 2, y: centre - height / 2, width: width, height: height)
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

/// What the lock screen shows: the cover, the song, the lyrics, the progress. White with a soft
/// shadow so it reads on any picture; each part is switched on or off in Settings.
private struct LockLyricsView: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore

    var body: some View {
        let p = store.prefs
        let index = controller.currentIndex
        let current = controller.currentText ?? ""
        let nextIndex = (index ?? -1) + 1
        let next = p.lockScreenNext && controller.lines.indices.contains(nextIndex) ? controller.lines[nextIndex].text : ""
        let size = CGFloat(min(max(p.lockScreenTextSize, 16), 72))
        let song = controller.snapshot
        VStack(spacing: 12) {
            if p.lockScreenCover, let art = controller.artwork {
                Image(nsImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 104, height: 104)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 10, x: 0, y: 3)
            }
            if p.lockScreenSong, let song {
                VStack(spacing: 2) {
                    Text(song.title)
                        .font(.system(size: 19, weight: .semibold))
                        .lineLimit(1)
                    if !song.artist.isEmpty {
                        Text(song.artist)
                            .font(.system(size: 15, weight: .medium))
                            .opacity(0.72)
                            .lineLimit(1)
                    }
                }
            }
            VStack(spacing: 10) {
                Text(current)
                    .font(.system(size: size, weight: .semibold, design: .rounded))
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                if !next.isEmpty {
                    Text(next)
                        .font(.system(size: max(13, size * 0.6), weight: .medium, design: .rounded))
                        .opacity(0.62)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .id(index ?? -1)
            .transition(.opacity)
            if (p.lockScreenProgress || p.lockScreenTimes), let song, song.duration > 0 {
                LockProgressView(snapshot: song, bar: p.lockScreenProgress, times: p.lockScreenTimes)
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 8, x: 0, y: 1)
        .padding(.horizontal, p.lockScreenBacking > 0 ? 30 : 0)
        .padding(.vertical, p.lockScreenBacking > 0 ? 22 : 0)
        .background {
            if p.lockScreenBacking > 0 {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.black.opacity(min(max(p.lockScreenBacking, 0), 0.8)))
            }
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.2), value: index)
    }
}

/// A thin bar and the time played and left, moving with the song.
private struct LockProgressView: View {
    let snapshot: PlaybackSnapshot
    let bar: Bool
    let times: Bool

    private func text(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let position = min(max(snapshot.position(at: ProcessInfo.processInfo.systemUptime), 0), snapshot.duration)
            VStack(spacing: 5) {
                if bar {
                    GeometryReader { box in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.28))
                            Capsule().fill(Color.white.opacity(0.92))
                                .frame(width: box.size.width * CGFloat(position / snapshot.duration))
                        }
                    }
                    .frame(height: 4)
                }
                if times {
                    HStack {
                        Text(text(position))
                        Spacer()
                        Text("-" + text(snapshot.duration - position))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .opacity(0.72)
                }
            }
            .frame(width: 340)
        }
    }
}
