// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Combine
import Foundation
import LyricBarCore

/// How the bars on the full-screen lyrics move.
enum SoundBarsMode: String, Codable, CaseIterable, Identifiable {
    case off, live, animated

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return tr("Off")
        case .live: return tr("Follow the music")
        case .animated: return tr("Just animate")
        }
    }
}

/// The heights of the bars for the frame being drawn. In "follow the music" it listens to the Mac's
/// sound; where that is not possible (an older macOS, no permission) it says so and animates.
@MainActor
final class SoundBars: ObservableObject {
    static let shared = SoundBars()

    enum Status: Equatable {
        case idle
        case listening
        /// Music is playing, but nothing has been heard: macOS is probably not allowing it.
        case heardNothing
        case unavailable(String)
    }

    @Published private(set) var status: Status = .idle

    private var mode = SoundBarsMode.off
    private var analyzer = SpectrumAnalyzer()
    private var tap: AnyObject?
    private var playingSince: TimeInterval?
    private var audibleAtStart: Int64 = 0
    private var users = 0

    /// A window that shows bars calls this when it opens, and `end()` when it closes.
    func begin(mode: SoundBarsMode) {
        users += 1
        apply(mode: mode)
    }

    func end() {
        users = max(0, users - 1)
        if users == 0 { shutDown() }
    }

    /// The setting changed while a window is open.
    func modeChanged(_ mode: SoundBarsMode) {
        guard users > 0 else { return }
        apply(mode: mode)
    }

    private func apply(mode newMode: SoundBarsMode) {
        guard newMode != mode || (newMode == .live && tap == nil && status == .idle) else { return }
        shutDown()
        mode = newMode
        guard newMode == .live else { return }
        guard #available(macOS 14.2, *) else {
            status = .unavailable(tr("Needs macOS 14.2 or later"))
            return
        }
        startTap()
    }

    @available(macOS 14.2, *)
    private func startTap() {
        let new = SystemAudioTap()
        new.onOutputChange = { [weak self] in
            Task { @MainActor in self?.restartTap() }
        }
        do {
            try new.start()
            tap = new
            analyzer = SpectrumAnalyzer(bandCount: 32, sampleRate: new.sampleRate)
            status = .listening
            EventLog.shared.note("sound bars: listening to the system sound at \(Int(new.sampleRate)) Hz")
        } catch {
            status = .unavailable("\(error)")
            EventLog.shared.note("sound bars: could not listen: \(error)")
        }
    }

    private func restartTap() {
        guard mode == .live, users > 0 else { return }
        if #available(macOS 14.2, *) {
            (tap as? SystemAudioTap)?.stop()
            tap = nil
            startTap()
        }
    }

    private func shutDown() {
        if #available(macOS 14.2, *) { (tap as? SystemAudioTap)?.stop() }
        tap = nil
        mode = .off
        playingSince = nil
        status = .idle
    }

    /// The bars for this frame; empty when they are switched off.
    func levels(time: Double, playing: Bool, uptime: TimeInterval) -> [Float] {
        switch mode {
        case .off:
            return []
        case .animated:
            return SpectrumAnalyzer.animated(time: time, playing: playing)
        case .live:
            guard #available(macOS 14.2, *), let tap = tap as? SystemAudioTap, tap.isRunning else {
                return SpectrumAnalyzer.animated(time: time, playing: playing)
            }
            if playing {
                if playingSince == nil { playingSince = uptime; audibleAtStart = tap.audibleSamples }
                // Eight seconds of music and not one audible sample: nothing is getting through.
                // Changed on the next turn: this runs while a view is being drawn, where publishing is not allowed.
                if let since = playingSince, uptime - since > 8, tap.audibleSamples == audibleAtStart, status == .listening {
                    DispatchQueue.main.async { [weak self] in self?.status = .heardNothing }
                } else if status == .heardNothing, tap.audibleSamples > audibleAtStart + 2000 {
                    DispatchQueue.main.async { [weak self] in self?.status = .listening }
                }
                return analyzer.analyze(tap.latest())
            }
            playingSince = nil
            return analyzer.settle()
        }
    }
}
