// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

extension ScreenshotRunner {
    /// Lines of a song that does not exist, with timing, so the panel shows lyrics without looking any up.
    private static let panelSongLRC = """
    [00:08.00]Night ferry crossing the bay
    [00:13.00]Windows glowing like embers
    [00:18.00]Salt on the rail, a city behind us
    [00:23.00]Every light is a name I remember
    [00:29.00]Hold the line, hold the line
    [00:34.00]We are only passing through
    [00:40.00]Morning is a long way off
    [00:46.00]But the water keeps the time
    [00:52.00]Hold the line, hold the line
    [00:58.00]Tell me what the harbour knew
    [01:05.00]Lantern, lantern, lead me home
    [01:12.00]Lantern, lantern, lead me home
    """

    static func panelCover() -> NSImage {
        NSImage(size: NSSize(width: 256, height: 256), flipped: false) { rect in
            let stops = [
                NSColor(srgbRed: 0.10, green: 0.18, blue: 0.38, alpha: 1),
                NSColor(srgbRed: 0.26, green: 0.52, blue: 0.70, alpha: 1),
                NSColor(srgbRed: 0.98, green: 0.74, blue: 0.40, alpha: 1),
            ]
            NSGradient(colors: stops)?.draw(in: rect, angle: 65)
            NSColor(white: 1, alpha: 0.9).setFill()
            NSBezierPath(ovalIn: NSRect(x: 160, y: 150, width: 56, height: 56)).fill()
            return true
        }
    }

    /// The menu bar panel with a made-up song playing, in the dark and the light look. A real popover
    /// cannot be captured here, so it is drawn in a plain window on the colour a popover has.
    func renderPanel() async {
        let controller = app.controller
        let store = app.store
        let savedAppearance = store.prefs.uiAppearance
        controller.setDemo(false)
        store.prefs.showOverlay = false
        app.monitor.pollingPausedForTesting = true
        app.monitor.setSnapshotForTesting(PlaybackSnapshot(
            trackID: "spotify:track:panelshot", title: "Night Ferry", artist: "Lantern Hours", album: "", duration: 214,
            artworkURL: nil, isPlaying: true, position: 31, sampledAt: ProcessInfo.processInfo.systemUptime
        ))
        for _ in 0..<40 {
            if controller.status != .loading && controller.status != .idle { break }
            await settle(0.25)
        }
        _ = controller.importLyrics(fileText: Self.panelSongLRC)
        controller.setArtworkForTesting(Self.panelCover())
        controller.setPanelWantsArtwork(true)
        store.pick(.bass)
        await settle(0.8)

        for (name, appearance, background) in [
            ("menubar-panel", NSAppearance.Name.darkAqua, NSColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 1)),
            ("menubar-panel-light", NSAppearance.Name.aqua, NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1)),
        ] {
            guard let view = app.testingPanel() else { continue }
            // The panel follows LyricBar's own light or dark setting, and "match system" is dark on the build machine.
            store.prefs.uiAppearance = appearance == .aqua ? .light : .dark
            let size = PlayerPanelView.size
            let host = NSHostingView(rootView: ZStack { Color(nsColor: background); view })
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false   // an NSWindow made in code is otherwise freed a second time on close
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            window.orderFront(nil)
            await settle(0.8)
            snapshot(window, name: name)
            window.close()
        }
        store.prefs.uiAppearance = savedAppearance
        controller.setPanelWantsArtwork(false)
        store.switchSoundOff()
        app.monitor.setSnapshotForTesting(nil)
    }
}
