import AppKit
import SwiftUI

/// A dark, chromeless-title window hosting a SwiftUI view, for settings and
/// lyric search. The content runs under the title bar; the traffic lights float
/// over it.
@MainActor
final class AuxWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let title: String
    private let size: CGSize
    private let makeContent: () -> AnyView
    var onClose: (() -> Void)?
    var nsWindow: NSWindow? { window }

    /// Matches `UI.window`.
    static let background = NSColor(red: 0.059, green: 0.055, blue: 0.052, alpha: 1)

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
            w.appearance = NSAppearance(named: .darkAqua)
            w.backgroundColor = Self.background
            // The window is a fixed size; the SwiftUI view fills it, title bar included.
            let hosting = NSHostingView(rootView: makeContent())
            hosting.sizingOptions = []
            w.contentView = hosting
            w.setContentSize(size)
            w.standardWindowButton(.zoomButton)?.isEnabled = false
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
