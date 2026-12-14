// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Sound (Apple Music's equalizer)

/// Picks a sound for Apple Music and lets the ten bands be tuned by hand. LyricBar changes
/// Music's own equalizer; it never touches the audio itself.
struct SoundSettings: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        CollapsibleSection(
            tr("Apple Music's equalizer"),
            footnote: tr("This changes Apple Music's own equalizer, so it applies to everything Music plays, even after you quit LyricBar. The sounds are starting points: tune them by ear. A preset called “LyricBar” is made in Music's equalizer, and boosts lower the overall level a little so the music doesn't clip.")
        ) {
            if store.prefs.musicApp != .appleMusic {
                Row(tr("Equalizer"), detail: tr("Works with Apple Music. Spotify doesn't let other apps change its equalizer.")) {
                    EmptyView()
                }
            } else {
                Row(tr("Sound mode"), detail: tr("Open Apple Music for a change to take effect.")) {
                    MenuPicker(selection: mode, options: modeOptions, width: 180)
                }
                if store.prefs.musicEQMode != "off" {
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(0..<MusicEQ.bandCount, id: \.self) { index in
                            bandColumn(index)
                        }
                    }
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(UI.row)
                }
            }
        }
    }

    private var modeOptions: [(value: String, title: String)] {
        [(value: "off", title: tr("Off"))]
            + MusicEQ.modes.map { (value: $0.id, title: Self.title(of: $0)) }
            + [(value: "custom", title: tr("Custom"))]
    }

    private var mode: Binding<String> {
        Binding(
            get: { store.prefs.musicEQMode },
            set: { id in
                var p = store.prefs
                if let preset = MusicEQ.mode(id: id) { p.musicEQBands = preset.bands }
                p.musicEQMode = id
                store.prefs = p
            }
        )
    }

    private func band(_ index: Int) -> Binding<Double> {
        Binding(
            get: { MusicEQ.clamped(store.prefs.musicEQBands)[index] },
            set: { value in
                var p = store.prefs
                var bands = MusicEQ.clamped(p.musicEQBands)
                bands[index] = value
                p.musicEQBands = MusicEQ.clamped(bands)
                p.musicEQMode = "custom"
                store.prefs = p
            }
        )
    }

    private func bandColumn(_ index: Int) -> some View {
        let gain = MusicEQ.clamped(store.prefs.musicEQBands)[index]
        let label = MusicEQ.bandLabels[index]
        return VStack(spacing: 6) {
            Text(Self.gainText(gain))
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(UI.textSecondary)
            LBSlider(value: band(index), range: -MusicEQ.maxGain...MusicEQ.maxGain, step: 0.5)
                .frame(width: 110)
                .rotationEffect(.degrees(-90))
                .frame(width: 26, height: 110)
                .accessibilityLabel(String(format: tr("%@ Hz"), label))
                .accessibilityValue(Self.gainText(gain) + " dB")
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(UI.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private static func gainText(_ gain: Double) -> String {
        if gain == 0 { return "0" }
        return gain.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%+.0f", gain) : String(format: "%+.1f", gain)
    }

    /// The names are listed one by one so each is a plain `tr("…")` that can be translated.
    private static func title(of mode: MusicEQ.Mode) -> String {
        switch mode.id {
        case "flat": return tr("Flat")
        case "bass": return tr("Bass boost")
        case "treble": return tr("Treble boost")
        case "vocal": return tr("Vocal")
        case "opera": return tr("Opera")
        case "rock": return tr("Rock")
        case "electronic": return tr("Electronic")
        default: return mode.title
        }
    }
}

// MARK: - Hide in chosen apps

/// The apps that keep the lyrics out of sight while they are in front.
struct HideInAppsSettings: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        CollapsibleSection(
            tr("Hide in these apps"),
            footnote: tr("The lyrics stay out of sight while one of these apps is in front, for example during a video call or a presentation, and come back when you switch away.")
        ) {
            ForEach(store.prefs.hideInApps, id: \.self) { id in
                Row(Self.appName(for: id)) {
                    Button(tr("Remove")) {
                        store.prefs.hideInApps.removeAll { $0 == id }
                    }
                    .buttonStyle(PillButtonStyle())
                }
            }
            Row(tr("Add an app"), detail: store.prefs.hideInApps.isEmpty ? tr("No apps yet.") : nil) {
                Button(tr("Choose…"), action: chooseApp)
                    .buttonStyle(PillButtonStyle())
            }
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.title = tr("Choose an app")
        panel.prompt = tr("Add")
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url,
              let id = Bundle(url: url)?.bundleIdentifier else { return }
        store.prefs.hideInApps = FrontAppRule.adding(id, to: store.prefs.hideInApps)
    }

    /// The name people know an app by, or its bundle ID when it isn't installed any more.
    static func appName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              let bundle = Bundle(url: url) else { return bundleID }
        let info = bundle.infoDictionary
        return (info?["CFBundleDisplayName"] as? String)
            ?? (info?["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
    }
}
