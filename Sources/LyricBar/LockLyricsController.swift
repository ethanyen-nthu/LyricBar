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
            .map { [$0.lockScreenMiddle ? 1 : 0, $0.appEnabled ? 1 : 0, $0.lockScreenMiddleHeight, $0.lockScreenMiddleX, $0.lockScreenCover ? 1 : 0, $0.lockScreenPrevious ? 1 : 0, $0.lockScreenWidth, $0.lockScreenBlockHeight] }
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
        return String(format: "showing %.0f x %.0f at %.0f, %.0f (%.0f%% across, %.0f%% down the screen), level %d, drawn by the system: %@, layer above the lock screen: %@",
                      f.width, f.height, f.minX, f.minY, Double(p.lockScreenMiddleX) * 100, Double(p.lockScreenMiddleHeight) * 100, panel.level.rawValue,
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

    /// Where the person put it (the middle of the screen, a little above halfway, until they choose).
    private func frame(on screen: NSScreen) -> NSRect {
        LockLyricsLayout.frame(on: screen, prefs: store.prefs)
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

/// How the parts of the lock screen sit: the cover above, left or right of the lines, the song
/// above or below them, everything left, centred or right. The real window and the preview
/// a person drags both use it, so what they see is what they get.
struct LockBlock<Cover: View, Current: View, Footer: View>: View {
    let prefs: Preferences
    let hasCover: Bool
    let title: String
    let artist: String
    let previous: String
    let next: String
    let cover: Cover
    let current: Current
    let footer: Footer

    init(
        prefs: Preferences,
        hasCover: Bool,
        title: String,
        artist: String,
        previous: String,
        next: String,
        @ViewBuilder cover: () -> Cover,
        @ViewBuilder current: () -> Current,
        @ViewBuilder footer: () -> Footer
    ) {
        self.prefs = prefs
        self.hasCover = hasCover
        self.title = title
        self.artist = artist
        self.previous = previous
        self.next = next
        self.cover = cover()
        self.current = current()
        self.footer = footer()
    }

    var body: some View {
        let p = prefs
        let size = CGFloat(min(max(p.lockScreenTextSize, 16), 72))
        let align = p.lockScreenAlign
        let side = p.lockScreenCoverPlace != .above
        let showSong = p.lockScreenSong && !title.isEmpty
        let song = VStack(alignment: align.horizontal, spacing: 2) {
            Text(title)
                .font(.system(size: 19, weight: .semibold))
                .lineLimit(1)
            if !artist.isEmpty {
                Text(artist)
                    .font(.system(size: 15, weight: .medium))
                    .opacity(0.72)
                    .lineLimit(1)
            }
        }
        let lines = VStack(alignment: align.horizontal, spacing: 10) {
            if !previous.isEmpty {
                Text(previous)
                    .font(.system(size: max(13, size * 0.6), weight: .medium, design: .rounded))
                    .opacity(0.5)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            current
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
        let text = VStack(alignment: align.horizontal, spacing: 12) {
            if showSong && !p.lockScreenSongBelow { song }
            lines
            if showSong && p.lockScreenSongBelow { song }
            footer
        }
        .multilineTextAlignment(align.textAlignment)
        .frame(maxWidth: .infinity, alignment: align.alignment)
        Group {
            if hasCover && side {
                HStack(spacing: 22) {
                    if p.lockScreenCoverPlace == .left { cover }
                    text
                    if p.lockScreenCoverPlace == .right { cover }
                }
            } else if hasCover {
                VStack(alignment: align.horizontal, spacing: 14) {
                    cover
                    text
                }
            } else {
                text
            }
        }
        .foregroundStyle(p.lockScreenColor.color)
        .shadow(color: .black.opacity(0.6), radius: 8, x: 0, y: 1)
        .padding(.horizontal, p.lockScreenBacking > 0 ? 30 : 0)
        .padding(.vertical, p.lockScreenBacking > 0 ? 22 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: align.alignment)
        .background {
            if p.lockScreenBacking > 0 {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.black.opacity(min(max(p.lockScreenBacking, 0), 0.8)))
            }
        }
    }
}

/// What the lock screen shows: the cover, the song, the lyrics, the progress.
private struct LockLyricsView: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore

    var body: some View {
        let p = store.prefs
        let index = controller.currentIndex
        let current = controller.currentText ?? ""
        let previousIndex = (index ?? 0) - 1
        let previous = p.lockScreenPrevious && index != nil && controller.lines.indices.contains(previousIndex) ? controller.lines[previousIndex].text : ""
        let nextIndex = (index ?? -1) + 1
        let next = p.lockScreenNext && controller.lines.indices.contains(nextIndex) ? controller.lines[nextIndex].text : ""
        let song = controller.snapshot
        let progress = p.lockScreenWordMode == .off ? nil : controller.topBarProgress()
        let art = p.lockScreenCover ? controller.artwork : nil
        let coverSize = CGFloat(min(max(p.lockScreenCoverSize, 48), 260))
        LockBlock(
            prefs: p,
            hasCover: art != nil,
            title: song?.title ?? "",
            artist: song?.artist ?? "",
            previous: previous,
            next: next,
            cover: {
                if let art {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: coverSize, height: coverSize)
                        .clipShape(RoundedRectangle(cornerRadius: coverSize * 0.14, style: .continuous))
                        .shadow(color: .black.opacity(0.45), radius: 10, x: 0, y: 3)
                }
            },
            current: {
                Group {
                    if let progress {
                        TopBarWords(text: current, color: p.lockScreenColor.color, mode: p.lockScreenWordMode, progress: progress, label: "lock screen")
                    } else {
                        Text(current)
                    }
                }
                .id(index ?? -1)
                .transition(.opacity)
            },
            footer: {
                if (p.lockScreenProgress || p.lockScreenTimes), let song, song.duration > 0 {
                    LockProgressView(snapshot: song, bar: p.lockScreenProgress, times: p.lockScreenTimes, color: p.lockScreenColor.color)
                }
            }
        )
        .animation(.easeOut(duration: 0.2), value: index)
    }
}

/// A thin bar and the time played and left, moving with the song.
struct LockProgressView: View {
    let snapshot: PlaybackSnapshot
    let bar: Bool
    let times: Bool
    var color: Color = .white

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
                            Capsule().fill(color.opacity(0.28))
                            Capsule().fill(color.opacity(0.92))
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
            .frame(maxWidth: 380)
        }
    }
}
