import AppKit
import LyricBarCore
import SwiftUI

/// Where the lyrics sit on the lock screen: the same numbers for the real window and for the
/// preview a person drags around to choose them.
enum LockLyricsLayout {
    static let height: CGFloat = 360
    static let centre = (x: 0.5, y: 0.46)

    static func width(on screen: NSScreen) -> CGFloat {
        min(screen.frame.width - 80, max(560, screen.frame.width * 0.55))
    }

    /// The window for a centre given as fractions of the screen: across from the left edge, and
    /// down from the top. Kept on the screen.
    static func frame(on screen: NSScreen, x: Double, y: Double) -> NSRect {
        let area = screen.frame
        let width = width(on: screen)
        let halfWidth = width / 2
        let cx = min(max(area.minX + area.width * CGFloat(x), area.minX + halfWidth), area.maxX - halfWidth)
        let cy = min(max(area.maxY - area.height * CGFloat(y), area.minY + height / 2), area.maxY - height / 2)
        return NSRect(x: cx - halfWidth, y: cy - height / 2, width: width, height: height)
    }

    /// The fractions a window's centre stands for.
    static func fractions(of frame: NSRect, on screen: NSScreen) -> (x: Double, y: Double) {
        let area = screen.frame
        let x = Double((frame.midX - area.minX) / max(area.width, 1))
        let y = Double((area.maxY - frame.midY) / max(area.height, 1))
        return (min(max(x, 0.05), 0.95), min(max(y, 0.1), 0.9))
    }
}

/// A panel that can be dragged by its background and still press its buttons.
private final class PositionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Shows a preview of the lock-screen lyrics on the screen, to drag to where they should go.
/// The place is saved when the person presses Done, and "Reset" puts it back in the middle.
@MainActor
final class LockPositionEditor {
    private let store: PreferencesStore
    private var panel: PositionPanel?

    var isEditing: Bool { panel != nil }
    var window: NSWindow? { panel }

    init(store: PreferencesStore) {
        self.store = store
    }

    func begin() {
        guard panel == nil, let screen = NSScreen.screens.first ?? NSScreen.main else { return }
        let p = store.prefs
        let target = LockLyricsLayout.frame(on: screen, x: p.lockScreenMiddleX, y: p.lockScreenMiddleHeight)
        let w = PositionPanel(contentRect: target, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.level = .floating
        w.hidesOnDeactivate = false
        w.isMovableByWindowBackground = true
        w.collectionBehavior = .lyricPanel(overFullscreen: true)
        w.title = tr("Place the lyrics on the lock screen")
        let host = FlatHostingView(rootView: LockPositionView(
            store: store,
            done: { [weak self] in self?.finish() },
            reset: { [weak self] in self?.resetToMiddle() }
        ))
        host.frame = NSRect(origin: .zero, size: target.size)
        host.autoresizingMask = [.width, .height]
        w.contentView = host
        w.setFrame(target, display: true)
        panel = w
        w.orderFrontRegardless()
        w.makeKey()
        EventLog.shared.note("lock screen: placing the lyrics")
    }

    /// Saves where the preview was left and puts it away.
    func finish() {
        guard let w = panel, let screen = w.screen ?? NSScreen.screens.first else { close(); return }
        let place = LockLyricsLayout.fractions(of: w.frame, on: screen)
        store.prefs.lockScreenMiddleX = place.x
        store.prefs.lockScreenMiddleHeight = place.y
        EventLog.shared.note(String(format: "lock screen: lyrics placed at %.0f%% across, %.0f%% down", place.x * 100, place.y * 100))
        close()
    }

    private func resetToMiddle() {
        guard let w = panel, let screen = w.screen ?? NSScreen.screens.first else { return }
        w.setFrame(LockLyricsLayout.frame(on: screen, x: LockLyricsLayout.centre.x, y: LockLyricsLayout.centre.y), display: true, animate: true)
    }

    /// Puts the preview away without saving (the app is closing, say).
    func close() {
        guard let w = panel else { return }
        panel = nil
        w.orderOut(nil)
        w.contentView = nil
        w.close()
    }
}

/// What the preview shows: the lyrics as they will look, with the person's own choices of size,
/// cover and extra lines, over a dashed outline of the space they take.
private struct LockPositionView: View {
    @ObservedObject var store: PreferencesStore
    var done: () -> Void
    var reset: () -> Void

    var body: some View {
        let p = store.prefs
        let size = CGFloat(min(max(p.lockScreenTextSize, 16), 72))
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.black.opacity(0.55))
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            VStack(spacing: 12) {
                if p.lockScreenCover {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 104, height: 104)
                        .overlay(Image(systemName: "music.note").font(.system(size: 34)).foregroundStyle(.white.opacity(0.8)))
                }
                if p.lockScreenSong {
                    VStack(spacing: 2) {
                        Text(tr("Song title")).font(.system(size: 19, weight: .semibold))
                        Text(tr("Artist")).font(.system(size: 15, weight: .medium)).opacity(0.72)
                    }
                }
                VStack(spacing: 10) {
                    Text(tr("The line being sung"))
                        .font(.system(size: size, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if p.lockScreenNext {
                        Text(tr("The next line"))
                            .font(.system(size: max(13, size * 0.6), weight: .medium, design: .rounded))
                            .opacity(0.62)
                    }
                }
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
            VStack {
                Text(tr("Drag this to where the lyrics should sit on the lock screen"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.black.opacity(0.5)))
                    .padding(.top, 14)
                Spacer()
                HStack(spacing: 10) {
                    Button(tr("Put back in the middle"), action: reset)
                        .buttonStyle(PreviewButtonStyle(filled: false))
                    Button(tr("Done"), action: done)
                        .buttonStyle(PreviewButtonStyle(filled: true))
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.bottom, 14)
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

/// Buttons for the dark preview: white on dark whatever the app's theme is.
private struct PreviewButtonStyle: ButtonStyle {
    let filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(filled ? Color.black : Color.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(filled ? Color.white : Color.white.opacity(configuration.isPressed ? 0.3 : 0.18))
            )
            .opacity(configuration.isPressed && filled ? 0.8 : 1)
    }
}
