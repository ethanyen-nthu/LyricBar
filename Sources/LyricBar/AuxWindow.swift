import AppKit
import SwiftUI

/// A regular titled window hosting a SwiftUI view, for settings and lyric search.
@MainActor
final class AuxWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let title: String
    private let makeContent: () -> AnyView
    var onClose: (() -> Void)?

    init<V: View>(title: String, @ViewBuilder content: @escaping () -> V) {
        self.title = title
        self.makeContent = { AnyView(content()) }
    }

    func show() {
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            w.title = title
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: makeContent())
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
