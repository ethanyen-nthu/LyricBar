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
            tr("Sound"),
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
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(UI.surface)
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

// MARK: - Sound effects (an equalizer and 8D for everything the Mac plays)

/// An equalizer and "8D" for the sound of every app, not only Apple Music. LyricBar listens to the
/// other apps through a Core Audio tap and plays what it hears back changed; see `AudioEffectsEngine`.
struct SoundEffectsSettings: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject private var effects = SoundEffects.shared

    private var settings: Binding<AudioEffectSettings> { $store.prefs.audioEffects }

    var body: some View {
        CollapsibleSection(
            tr("Sound effects (experimental)"),
            footnote: tr("An equalizer and 8D for everything your Mac plays, Spotify and browsers included. LyricBar listens to the other apps' sound (macOS asks for System Audio Recording the first time), changes it and plays it in their place; it does not record or send anything. Nobody has listened to this on a real Mac yet. If no sound reaches it, or anything fails, it switches itself off and gives the sound back. Quitting LyricBar gives it back too.")
        ) {
            ToggleRow(title: tr("Equalizer"), isOn: settings.equalizerOn)
            if store.prefs.audioEffects.equalizerOn {
                Row(tr("Sound")) {
                    MenuPicker(selection: preset, options: presetOptions, width: 180)
                }
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(0..<AudioEffectSettings.bandCount, id: \.self) { index in
                        bandColumn(index)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(UI.surface)
            }
            ToggleRow(
                title: tr("8D audio"),
                detail: tr("The sound circles slowly around your head. Best with headphones."),
                isOn: settings.eightDOn
            )
            if store.prefs.audioEffects.eightDOn {
                SliderRow(title: tr("One trip round"), value: settings.eightDSeconds, range: AudioEffectSettings.secondsRange, step: 0.5, suffix: " s")
                SliderRow(title: tr("How far to the sides"), value: settings.eightDDepth, range: 0...1, step: 0.05, suffix: "%", scaled: true)
                SliderRow(title: tr("Room echo"), value: settings.eightDRoom, range: 0...1, step: 0.05, suffix: "%", scaled: true)
            }
            if store.prefs.audioEffects.isActive {
                SoundEffectsStatusRow()
            }
        }
    }

    // MARK: Presets and bands

    private var presetOptions: [(value: String, title: String)] {
        EQPreset.allCases.map { (value: $0.rawValue, title: Self.title(of: $0)) } + [(value: "custom", title: tr("Custom"))]
    }

    private var preset: Binding<String> {
        Binding(
            get: { EQPreset.matching(store.prefs.audioEffects.gains)?.rawValue ?? "custom" },
            set: { id in
                guard let chosen = EQPreset(rawValue: id) else { return }
                store.prefs.audioEffects.gains = chosen.gains
            }
        )
    }

    private func band(_ index: Int) -> Binding<Double> {
        Binding(
            get: { store.prefs.audioEffects.gains[index] },
            set: { value in
                var next = store.prefs.audioEffects
                next.gains[index] = value
                store.prefs.audioEffects = next.clamped()
            }
        )
    }

    private func bandColumn(_ index: Int) -> some View {
        let gain = store.prefs.audioEffects.gains[index]
        let frequency = AudioEffectSettings.frequencies[index]
        let label = frequency >= 1_000 ? String(format: "%gk", frequency / 1_000) : String(format: "%g", frequency)
        return VStack(spacing: 6) {
            Text(Self.gainText(gain))
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(UI.textSecondary)
            LBSlider(value: band(index), range: AudioEffectSettings.gainRange, step: 0.5)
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

    private static func title(of preset: EQPreset) -> String {
        switch preset {
        case .flat: return tr("Flat")
        case .bass: return tr("Bass boost")
        case .treble: return tr("Treble boost")
        case .vocal: return tr("Vocal")
        case .rock: return tr("Rock")
        case .electronic: return tr("Electronic")
        case .loudness: return tr("Loudness")
        }
    }
}

/// Whether the effects are working, and what to do when they are not.
private struct SoundEffectsStatusRow: View {
    @ObservedObject private var effects = SoundEffects.shared

    private var text: String {
        switch effects.status {
        case .off: return tr("Off.")
        case .running(let count): return String(format: tr("Working on the sound of %d apps."), count)
        case .waiting: return tr("Waiting for an app to start making sound.")
        case .heardNothing: return tr("No sound reached it while music played, so it switched itself off. Allow LyricBar under System Settings, Privacy & Security, Screen & System Audio Recording, then switch it on again.")
        case .unavailable(let why): return String(format: tr("Can't work: %@. The sound is untouched."), why)
        }
    }

    private var isProblem: Bool {
        switch effects.status {
        case .heardNothing, .unavailable: return true
        default: return false
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(isProblem ? UI.warn : UI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if effects.status == .heardNothing {
                Button(tr("Open Settings")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(PillButtonStyle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UI.surface)
        .overlay(alignment: .bottom) { UI.line.frame(height: 1) }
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
