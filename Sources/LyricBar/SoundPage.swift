// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

// MARK: - The Sound page

/// LyricBar's own equalizer and 8D audio, for everything the Mac plays (Spotify, Apple Music and
/// browsers included). LyricBar listens to the other apps through a Core Audio tap and plays what it
/// hears back changed; see `AudioEffectsEngine`.
struct SoundPage: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var browser: BrowserVideoMonitor

    private var settings: Binding<AudioEffectSettings> { $store.prefs.audioEffects }

    var body: some View {
        SettingsPage(tr("Sound"), tr("Changes the sound of everything your Mac plays: music, films and games.")) {
            SoundStatusStrip(settings: settings)
            QuickLooks(settings: settings)

            VStack(alignment: .leading, spacing: 10) {
                TableLabel(tr("Output"))
                VStack(spacing: 0) {
                    OutputPicker()
                }
                .overlay(alignment: .top) { UI.rule.frame(height: 1) }
            }

            VStack(alignment: .leading, spacing: 10) {
                TableLabel(tr("Make your own"))
                VStack(alignment: .leading, spacing: 0) {
                    CollapsibleSection(tr("Bass and tone"), detail: bassAndTone) {
                    SoundCard(
                        symbol: "speaker.wave.3",
                        title: tr("Bass boost"),
                        detail: tr("Strong, deep bass, from drum hits to long notes, with the voice kept clear."),
                        isOn: settings.bassOn
                    ) {
                        LabeledSlider(title: tr("How strong it is"), text: String(format: "%.0f%%", store.prefs.audioEffects.bassAmount * 100)) {
                            LBSlider(value: settings.bassAmount, range: 0.1...1, step: 0.05)
                        }
                        BassNote()
                    }

                    SoundCard(
                        symbol: "slider.vertical.3",
                        title: tr("Equalizer"),
                        detail: tr("Ten bands, from deep bass to air."),
                        isOn: settings.equalizerOn
                    ) {
                        VStack(alignment: .leading, spacing: 14) {
                            PresetChips(settings: settings)
                            EQGraph(settings: settings)
                            HStack(spacing: 10) {
                                Text(levelNote)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(UI.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                Button(tr("Reset")) {
                                    withAnimation(.lbOut(0.25)) { settings.wrappedValue.gains = EQPreset.flat.gains }
                                }
                                .buttonStyle(PillButtonStyle())
                                .disabled(!store.prefs.audioEffects.gains.contains { $0 != 0 })
                            }
                        }
                    }

                    SoundCard(
                        symbol: "recordingtape",
                        title: tr("Lo-fi"),
                        detail: tr("Warm, narrow and a little unsteady, like an old tape."),
                        isOn: settings.lofiOn
                    ) {
                        LabeledSlider(title: tr("Amount"), text: String(format: "%.0f%%", store.prefs.audioEffects.lofiAmount * 100)) {
                            LBSlider(value: settings.lofiAmount, range: 0...1, step: 0.05)
                        }
                    }

                    SoundCard(
                        symbol: "speaker.wave.1",
                        title: tr("Muffled"),
                        detail: tr("As if the music is playing in the next room."),
                        isOn: settings.muffleOn
                    ) {
                        LabeledSlider(title: tr("How shut the door is"), text: String(format: "%.0f%%", store.prefs.audioEffects.muffleAmount * 100)) {
                            LBSlider(value: settings.muffleAmount, range: 0...1, step: 0.05)
                        }
                    }
                    }

                    CollapsibleSection(tr("Space around you"), detail: space) {
                    SoundCard(
                        symbol: "hifispeaker.2",
                        title: tr("Surround"),
                        detail: tr("Plays the room, the crowd and the music of a film around you, and keeps voices in front. For films, games and live recordings."),
                        isOn: settings.surroundOn
                    ) {
                        LabeledSlider(title: tr("Amount"), text: String(format: "%.0f%%", store.prefs.audioEffects.surroundAmount * 100)) {
                            LBSlider(value: settings.surroundAmount, range: 0...1, step: 0.05)
                        }
                    }

                    SoundCard(
                        symbol: "arrow.left.and.right",
                        title: tr("Wider sound"),
                        detail: tr("A wider stereo picture, with the bass kept in the middle."),
                        isOn: settings.wideOn
                    ) {
                        LabeledSlider(title: tr("Amount"), text: String(format: "%.0f%%", store.prefs.audioEffects.wideAmount * 100)) {
                            LBSlider(value: settings.wideAmount, range: 0...1, step: 0.05)
                        }
                    }

                    SoundCard(
                        symbol: "waveform.path",
                        title: tr("Reverb"),
                        detail: tr("Space around the sound, from a small room to a long hall."),
                        isOn: settings.reverbOn
                    ) {
                        VStack(alignment: .leading, spacing: 14) {
                            WrapLayout(spacing: 7) {
                                ForEach(ReverbPreset.allCases, id: \.self) { preset in
                                    ChipButton(title: preset.title, selected: preset.matches(store.prefs.audioEffects)) {
                                        withAnimation(.lbOut(0.28)) {
                                            settings.wrappedValue.reverbAmount = preset.amount
                                            settings.wrappedValue.reverbSize = preset.size
                                        }
                                    }
                                }
                            }
                            LabeledSlider(title: tr("Amount"), text: String(format: "%.0f%%", store.prefs.audioEffects.reverbAmount * 100)) {
                                LBSlider(value: settings.reverbAmount, range: 0...1, step: 0.05)
                            }
                            LabeledSlider(title: tr("How long it rings"), text: String(format: "%.1f s", 0.5 + store.prefs.audioEffects.reverbSize * 2.75)) {
                                LBSlider(value: settings.reverbSize, range: 0...1, step: 0.05)
                            }
                        }
                    }

                    SoundCard(
                        symbol: "circle.dashed",
                        title: tr("8D audio"),
                        detail: tr("The sound circles slowly around your head. Best with headphones."),
                        isOn: settings.eightDOn
                    ) {
                        HStack(alignment: .center, spacing: 22) {
                            OrbitView(seconds: store.prefs.audioEffects.eightDSeconds, depth: store.prefs.audioEffects.eightDDepth)
                                .frame(width: 150, height: 150)
                            VStack(spacing: 14) {
                                LabeledSlider(title: tr("One trip round"), text: String(format: "%.1f s", store.prefs.audioEffects.eightDSeconds)) {
                                    LBSlider(value: settings.eightDSeconds, range: AudioEffectSettings.secondsRange, step: 0.5)
                                }
                                LabeledSlider(title: tr("How far to the sides"), text: String(format: "%.0f%%", store.prefs.audioEffects.eightDDepth * 100)) {
                                    LBSlider(value: settings.eightDDepth, range: 0...1, step: 0.05)
                                }
                                LabeledSlider(title: tr("Room echo"), text: String(format: "%.0f%%", store.prefs.audioEffects.eightDRoom * 100)) {
                                    LBSlider(value: settings.eightDRoom, range: 0...1, step: 0.05)
                                }
                            }
                        }
                    }
                    }

                    CollapsibleSection(tr("Voices and key"), detail: voices) {
                    SoundCard(
                        symbol: "person.wave.2",
                        title: tr("Clear voices"),
                        detail: tr("Brings speech forward and turns down what covers it. For films, shows and podcasts."),
                        isOn: settings.voiceOn
                    ) {
                        LabeledSlider(title: tr("Amount"), text: String(format: "%.0f%%", store.prefs.audioEffects.voiceAmount * 100)) {
                            LBSlider(value: settings.voiceAmount, range: 0...1, step: 0.05)
                        }
                    }

                    SoundCard(
                        symbol: "mic.slash",
                        title: tr("Vocal remover"),
                        detail: tr("Takes the singer out of the middle so you can sing along. It works best when the voice is in the centre of the mix."),
                        isOn: settings.vocalCutOn
                    ) {
                        LabeledSlider(title: tr("Amount"), text: String(format: "%.0f%%", store.prefs.audioEffects.vocalCutAmount * 100)) {
                            LBSlider(value: settings.vocalCutAmount, range: 0...1, step: 0.05)
                        }
                    }

                    SoundCard(
                        symbol: "music.mic",
                        title: tr("Harmony"),
                        detail: tr("A second voice that sings along, made from the singer's own. It follows the note being sung and stays quiet when nobody sings. Clearest on songs with a strong voice and few instruments."),
                        isOn: settings.harmonyOn
                    ) {
                        HarmonyControls(settings: settings)
                    }

                    SoundCard(
                        symbol: "tuningfork",
                        title: tr("Pitch"),
                        detail: tr("Lower or raise everything your Mac plays, at the same speed, or have every song played in the key you pick."),
                        isOn: settings.pitchOn
                    ) {
                        PitchControls(settings: settings)
                    }
                    }

                    CollapsibleSection(tr("Loudness and noise"), detail: loudness) {
                    SoundCard(
                        symbol: "moon",
                        title: tr("Late night"),
                        detail: tr("Quiet speech comes up and loud scenes come down, so you can leave the volume alone."),
                        isOn: settings.nightOn
                    ) {
                        LabeledSlider(title: tr("Amount"), text: String(format: "%.0f%%", store.prefs.audioEffects.nightAmount * 100)) {
                            LBSlider(value: settings.nightAmount, range: 0...1, step: 0.05)
                        }
                    }

                    SoundCard(
                        symbol: "ear",
                        title: tr("Block out noise"),
                        detail: tr("Makes the noise around you harder to hear, on any headphones: it lifts the quiet parts of your music and plays a soft sound underneath. Real noise cancelling needs a microphone in the headphones; if yours have it, use both."),
                        isOn: settings.blockNoiseOn
                    ) {
                        BlockNoiseControls(settings: settings)
                    }
                        RealNoiseCancellingRow()

                    SoundCard(
                        symbol: "speaker.wave.2",
                        title: tr("Keep the volume steady"),
                        detail: tr("Gives back the loudness the effects take away, up to 6 dB and never past what the music's peaks allow. Turn it off to hear exactly what the effects do."),
                        isOn: settings.keepVolume
                    ) {
                        GivingBackNote()
                    }
                    }

                    CollapsibleSection(tr("Speed"), detail: store.prefs.browserSpeedOn ? String(format: tr("On: %@"), tr("Video speed")) : tr("YouTube slower or faster")) {
                        VideoSpeedCard(store: store, browser: browser)
                    }

                    CollapsibleSection(tr("Sound quality"), detail: tr("Tune for your headphones, and see what limits it")) {
                        QualityRows(settings: settings)
                    }

                    if store.prefs.musicApp == .appleMusic, !Self.canChangeSound || store.prefs.musicEQMode != "off" {
                        SoundSettings(store: store)
                    }

                    CollapsibleSection(
                        tr("How it works"),
                        footnote: tr("Nothing is recorded or sent anywhere. If no sound reaches LyricBar, or anything fails, the effects switch themselves off and the sound goes back to the apps. Quitting LyricBar gives it back too.")
                    ) {
                        Row(tr("Listens, changes, plays"), detail: tr("macOS asks for System Audio Recording the first time. LyricBar then listens to the other apps' sound, runs it through the effects, and plays it in their place, a few milliseconds later. A limiter that looks ahead keeps loud music from clipping.")) { EmptyView() }
                        Row(tr("Sound, not speed"), detail: tr("These change how music sounds, not how fast it plays. A live sound can't be slowed down: it would fall further behind every second. Spotify and Apple Music have no speed control LyricBar can use, so Video speed works for YouTube and YouTube Music in a browser.")) { EmptyView() }
                    }
                }
            }
        }
    }

    /// The Mac's sound can be changed from macOS 14.2 on. Before that, and for whoever set it already, there is Apple Music's own equalizer.
    private static var canChangeSound: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    /// What is on in a closed group, or what is in it when nothing is.
    private func says(_ effects: [(on: Bool, name: String)], otherwise: String) -> String {
        let on = effects.filter(\.on).map(\.name)
        return on.isEmpty ? otherwise : String(format: tr("On: %@"), on.joined(separator: ", "))
    }

    private var bassAndTone: String {
        let s = store.prefs.audioEffects
        return says([(s.bassOn, tr("Bass boost")), (s.equalizerOn, tr("Equalizer")), (s.lofiOn, tr("Lo-fi")), (s.muffleOn, tr("Muffled"))],
                    otherwise: tr("Bass boost, equalizer, lo-fi, muffled"))
    }

    private var space: String {
        let s = store.prefs.audioEffects
        return says([(s.surroundOn, tr("Surround")), (s.wideOn, tr("Wider sound")), (s.reverbOn, tr("Reverb")), (s.eightDOn, tr("8D audio"))],
                    otherwise: tr("Surround, wider sound, reverb, 8D"))
    }

    private var voices: String {
        let s = store.prefs.audioEffects
        return says([(s.voiceOn, tr("Clear voices")), (s.vocalCutOn, tr("Vocal remover")), (s.harmonyOn, tr("Harmony")), (s.pitchOn, tr("Pitch"))],
                    otherwise: tr("Clear voices, karaoke, harmony, pitch"))
    }

    private var loudness: String {
        let s = store.prefs.audioEffects
        return says([(s.nightOn, tr("Late night")), (s.blockNoiseOn, tr("Block out noise"))],
                    otherwise: tr("Late night, block out noise, steady volume"))
    }

    private var levelNote: String {
        let level = store.prefs.audioEffects.autoLevel
        if store.prefs.audioEffects.equalizerOn, level < -0.1 {
            return String(format: tr("Turned down %.1f dB to make room for the boosts, so loud music stays clean."), -level)
        }
        return tr("Drag the dots up or down to shape the sound.")
    }
}

// MARK: - Quick looks

private extension SoundLook {
    var title: String {
        switch self {
        case .cinema: return tr("Cinema")
        case .home: return tr("Home theater")
        case .voices: return tr("Clear voices")
        case .night: return tr("Late night")
        case .games: return tr("Games")
        case .live: return tr("Live show")
        case .party: return tr("Party")
        case .bass: return tr("Bass boost")
        case .dreamy: return tr("Dreamy")
        case .club: return tr("Next room")
        case .lofi: return tr("Lo-fi")
        case .karaoke: return tr("Karaoke")
        case .concert: return tr("Concert hall")
        case .eightD: return tr("8D")
        }
    }

    var detail: String {
        switch self {
        case .cinema: return tr("Like a movie theater: sound all around you, deep bass, and voices clear in front.")
        case .home: return tr("Like good speakers in a living room: closer and drier than the cinema.")
        case .voices: return tr("Speech first, for shows, podcasts and films where people mumble.")
        case .night: return tr("Quiet speech up, loud scenes down, little bass, so nobody wakes up.")
        case .games: return tr("Wide, with footsteps and small sounds easier to place.")
        case .live: return tr("As if you stand in the crowd: wide, with the hall and the bass around you.")
        case .party: return tr("Big bass and bright highs, for loudspeakers and a full room.")
        case .bass: return tr("Strong, deep bass, from drum hits to long notes, with the voice kept clear.")
        case .dreamy: return tr("Plenty of reverb and a softer top: the sound of slowed and reverb songs, at normal speed.")
        case .club: return tr("Bass up and everything else muffled, as if the party is in the next room.")
        case .lofi: return tr("Warm, narrow and a little wobbly, like an old tape in a small room.")
        case .karaoke: return tr("Takes the singer out of the middle so you can sing along.")
        case .concert: return tr("A big hall around you, and wide.")
        case .eightD: return tr("The sound circles slowly around your head. Best with headphones.")
        }
    }
}

/// One tap sets several effects at once, for the sounds people ask for by name.
private struct QuickLooks: View {
    @Binding var settings: AudioEffectSettings

    private func chips(_ looks: [SoundLook], active: SoundLook?) -> some View {
        WrapLayout(spacing: 7) {
            ForEach(looks, id: \.self) { look in
                ChipButton(title: look.title, selected: active == look) {
                    withAnimation(.lbOut(0.28)) {
                        // A second tap takes it off again.
                        if active == look, !settings.paused { settings.switchAllOff(); return }
                        var next = look.settings
                        next.keepVolume = settings.keepVolume
                        settings = next
                    }
                }
            }
        }
    }

    var body: some View {
        let active = SoundLook.matching(settings)
        VStack(alignment: .leading, spacing: 12) {
            TableLabel(tr("For films, shows and games"))
            chips(SoundLook.forWatching, active: active)
            TableLabel(tr("For music"))
                .padding(.top, 8)
            chips(SoundLook.forMusic, active: active)
            if active == nil, settings.isOn {
                Button(tr("Switch every effect off")) {
                    withAnimation(.lbOut(0.28)) { settings.switchAllOff() }
                }
                .buttonStyle(PillButtonStyle())
            }
            Text(active?.detail ?? tr("Pick one, tap it again to take it off. To change it, open a group under Make your own."))
                .font(.system(size: 11.5))
                .foregroundStyle(UI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsAnchor(tr("Quick looks"))
    }
}

// MARK: - Video speed

/// Plays YouTube and YouTube Music in the browser slower or faster, through the tab LyricBar already
/// reads. The lyrics follow, because they follow the video's own time.
private struct VideoSpeedCard: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var browser: BrowserVideoMonitor

    private struct Choice: Identifiable {
        var id: Double { speed }
        let title: String
        let speed: Double
    }

    private var choices: [Choice] {
        [
            Choice(title: tr("Slower"), speed: 0.75),
            Choice(title: tr("Slowed"), speed: 0.85),
            Choice(title: tr("Normal"), speed: 1),
            Choice(title: tr("Sped up"), speed: 1.2),
            Choice(title: tr("Faster"), speed: 1.4),
        ]
    }

    /// What the speed is doing to the video right now, or nil when there is nothing to add.
    private var liveNote: (text: String, warn: Bool)? {
        guard store.prefs.youTubeEnabled, store.prefs.appEnabled else { return nil }
        switch browser.status {
        case .musicPlaying:
            return (tr("Spotify or Apple Music is playing, and LyricBar can't change the speed of those. Play a YouTube video in the browser to use this."), true)
        case .noBrowser, .noVideoTab:
            return (tr("No YouTube video is open in the browser right now, so there is nothing to change the speed of."), true)
        case .watching(let name, _):
            guard abs(store.prefs.browserSpeed - 1) > 0.011, let rate = browser.snapshot?.rate else { return nil }
            if abs(rate - store.prefs.browserSpeed) < 0.011 {
                return (String(format: tr("Playing at %1$.2f× in %2$@."), rate, name), false)
            }
            return (String(format: tr("The video in %1$@ is at %2$.2f× right now, not the %3$.2f× set here."), name, rate, store.prefs.browserSpeed), true)
        default:
            return nil
        }
    }

    var body: some View {
        SoundCard(
            symbol: "speedometer",
            title: tr("Video speed"),
            detail: tr("Slow a YouTube or YouTube Music video down, or speed it up. The lyrics keep up."),
            isOn: $store.prefs.browserSpeedOn
        ) {
            VStack(alignment: .leading, spacing: 14) {
                WrapLayout(spacing: 7) {
                    ForEach(choices) { choice in
                        ChipButton(title: choice.title, selected: abs(store.prefs.browserSpeed - choice.speed) < 0.011) {
                            withAnimation(.lbOut(0.28)) { store.prefs.browserSpeed = choice.speed }
                        }
                    }
                }
                LabeledSlider(title: tr("Speed"), text: String(format: "%.2f×", store.prefs.browserSpeed)) {
                    LBSlider(value: $store.prefs.browserSpeed, range: 0.5...2, step: 0.05)
                }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Pitch follows speed"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(UI.textPrimary)
                        Text(tr("On: slower also sounds lower, like a record played slowly. Off: voices keep their pitch."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(UI.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Toggle(tr("Pitch follows speed"), isOn: $store.prefs.browserSpeedPitch)
                        .toggleStyle(LBSwitchStyle())
                        .labelsHidden()
                }
                if let note = liveNote {
                    Text(note.text)
                        .font(.system(size: 11.5))
                        .foregroundStyle(note.warn ? UI.warn : UI.ok)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !(store.prefs.youTubeEnabled && store.prefs.appEnabled) {
                    Text(tr("Turn on Browser on the General page first: LyricBar changes the speed through the browser tab it is already watching."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(UI.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(tr("Works for YouTube and YouTube Music in Chrome, Brave, Edge, Vivaldi, Arc and Safari. Spotify and Apple Music can't be sped up or slowed down by LyricBar."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(UI.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Status

/// Whether the effects are working, and what to do when they are not.
private struct SoundStatusStrip: View {
    @Binding var settings: AudioEffectSettings
    @ObservedObject private var effects = SoundEffects.shared

    private var on: Bool { settings.isHeard }

    /// The one switch for every effect. With none switched on there is nothing for it to do.
    private var all: Binding<Bool> {
        Binding(get: { settings.isHeard }, set: { settings.paused = !$0 })
    }

    private var text: String {
        if settings.isOn, settings.paused { return tr("Off for now: you hear the music as it is. Everything you set below is kept.") }
        if !on { return tr("Pick a quick look or switch an effect on and the sound of your Mac changes.") }
        switch effects.status {
        case .off: return tr("Starting…")
        case .running(let count): return String(format: tr("Working on the sound of %d apps."), count)
        case .waiting: return tr("Waiting for an app to start making sound.")
        case .heardNothing: return tr("No sound reached it while music played, so it switched itself off. Allow LyricBar under System Settings, Privacy & Security, Screen & System Audio Recording, then switch it on again.")
        case .unavailable(let why): return String(format: tr("Can't work: %@. The sound is untouched."), why)
        }
    }

    private var tone: Color {
        guard on else { return UI.textTertiary }
        switch effects.status {
        case .running: return UI.ok
        case .heardNothing, .unavailable: return UI.warn
        default: return UI.accent
        }
    }

    private var isProblem: Bool {
        guard on else { return false }
        switch effects.status {
        case .heardNothing, .unavailable: return true
        default: return false
        }
    }

    var body: some View {
        HStack(spacing: 11) {
            Rectangle()
                .fill(tone)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Sound effects"))
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(UI.textPrimary)
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(isProblem ? UI.warn : UI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if on, case .running = effects.status, let level = effects.level {
                Text(String(format: tr("%+.1f dB against the original"), level.change))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(UI.textSecondary)
                    .help(tr("How much louder or quieter your music is with the effects on, measured over the last few seconds."))
            }
            if on, effects.status == .heardNothing {
                Button(tr("Open Settings")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(PillButtonStyle())
            }
            Toggle(tr("Sound effects"), isOn: all)
                .toggleStyle(LBSwitchStyle())
                .labelsHidden()
                .disabled(!settings.isOn)
                .opacity(settings.isOn ? 1 : 0.4)
                .help(tr("All sound effects off, or back on as they were, to compare."))
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { UI.rule.frame(height: 1) }
        .overlay(alignment: .bottom) { UI.line.frame(height: 1) }
        .animation(.lbOut(0.2), value: on)
        .settingsAnchor(tr("Sound effects"))
    }
}

/// What the volume match is doing right now.
private struct GivingBackNote: View {
    @ObservedObject private var effects = SoundEffects.shared

    var body: some View {
        Text(effects.givingBack > 0.05
             ? String(format: tr("Giving back %.1f dB right now."), effects.givingBack)
             : tr("Nothing to give back right now."))
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(UI.textTertiary)
    }
}

// MARK: - A card with a switch

/// A feature with its own switch in the header, and its controls opening below it.
private struct SoundCard<Content: View>: View {
    let symbol: String
    let title: String
    let detail: String
    @Binding var isOn: Bool
    let content: Content

    init(symbol: String, title: String, detail: String, isOn: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        _isOn = isOn
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .regular))
                    .frame(width: 20)
                    .foregroundStyle(isOn ? UI.accent : UI.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(UI.textPrimary)
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(UI.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Toggle(title, isOn: $isOn)
                    .toggleStyle(LBSwitchStyle())
                    .labelsHidden()
            }
            .padding(.vertical, 13)
            Reveal(isOpen: isOn) {
                content
                    .padding(.leading, 34)
                    .padding(.top, 2)
                    .padding(.bottom, 18)
            }
        }
        .overlay(alignment: .bottom) { UI.line.frame(height: 1) }
        .animation(.lbOut(0.32), value: isOn)
        .settingsAnchor(title)
    }
}

/// Which speakers or headphones the Mac plays on.
private struct OutputPicker: View {
    @ObservedObject private var list = OutputDeviceList.shared

    private var choice: Binding<String> {
        Binding(
            get: { list.devices.first { $0.id == list.current }?.uid ?? "" },
            set: { uid in
                guard let device = list.devices.first(where: { $0.uid == uid }) else { return }
                OutputDevices.use(device)
                list.refresh()
            }
        )
    }

    var body: some View {
        Row(
            tr("Play the sound on"),
            detail: tr("AirPods, a Bluetooth speaker, your Mac: pick any that is connected. The whole Mac switches to it, effects included.")
        ) {
            MenuPicker(
                selection: choice,
                options: list.devices.map { (value: $0.uid, title: $0.transport.isEmpty ? $0.name : "\($0.name), \($0.transport)") },
                width: 230
            )
        }
        .onAppear { list.start() }
    }
}

/// What makes the music sound better, and what stands in the way of it right now.
private struct QualityRows: View {
    @Binding var settings: AudioEffectSettings
    @ObservedObject private var list = OutputDeviceList.shared

    private var device: OutputDevice? { list.devices.first { $0.id == list.current } }
    private var suggested: HeadphoneTuning? { device.flatMap { HeadphoneTuning.suggestion(for: $0.name) } }

    private var tuning: Binding<String> {
        Binding(
            get: { settings.equalizerOn ? (HeadphoneTuning.matching(settings.gains)?.name ?? "") : "" },
            set: { name in
                withAnimation(.lbOut(0.28)) {
                    if let picked = HeadphoneTuning.all.first(where: { $0.name == name }) {
                        settings.gains = picked.gains
                        settings.equalizerOn = true
                    } else {
                        settings.gains = EQPreset.flat.gains
                    }
                }
            }
        )
    }

    private var tunings: [(value: String, title: String)] {
        let first = suggested.map { [(value: $0.name, title: String(format: tr("%@ (yours)"), $0.name))] } ?? []
        return [(value: "", title: tr("None"))] + first + HeadphoneTuning.all.filter { $0 != suggested }.map { (value: $0.name, title: $0.name) }
    }

    /// The effects that change the music on purpose, and so cover some of its detail.
    private var covering: [String] {
        [
            settings.bassOn ? tr("Bass boost") : nil, settings.harmonyOn ? tr("Harmony") : nil,
            settings.eightDOn ? tr("8D audio") : nil, settings.reverbOn ? tr("Reverb") : nil, settings.lofiOn ? tr("Lo-fi") : nil,
            settings.muffleOn ? tr("Muffled") : nil, settings.vocalCutOn ? tr("Vocal remover") : nil,
            settings.wideOn ? tr("Wider sound") : nil, settings.pitchOn ? tr("Pitch") : nil,
        ].compactMap { $0 }
    }

    private var limit: String {
        guard let device else { return tr("No output was found.") }
        let bluetooth = device.transport == "Bluetooth"
        let rate = OutputDevices.sampleRate(device.id)
        if bluetooth, rate > 0, rate <= 24_000 {
            return tr("An app is using this headphone's microphone, so the Mac has switched it to phone-call quality. Close that app, or pick another microphone in System Settings, Sound.")
        }
        if bluetooth {
            return tr("Bluetooth squeezes the music on its way. In Spotify, set the streaming quality to Very high and switch off Normalize volume. Lossless only makes a difference with a cable.")
        }
        return tr("This output can play everything your music app sends. In Spotify, choose Lossless or Very high and switch off Normalize volume.")
    }

    var body: some View {
        Row(
            tr("Tune for your headphones"),
            detail: tr("Sets the equalizer to even out what your headphones add or leave out, from open measurements of each model.")
        ) {
            MenuPicker(selection: tuning, options: tunings, width: 230)
        }
        Row(
            tr("Clearest sound"),
            detail: covering.isEmpty
                ? tr("Nothing is covering the detail: the music plays as it was mixed.")
                : String(format: tr("On now: %@. These change the music on purpose and cover some of its detail."), covering.joined(separator: ", "))
        ) {
            Button(tr("Turn these off")) {
                withAnimation(.lbOut(0.28)) {
                    settings.bassOn = false
                    settings.harmonyOn = false
                    settings.eightDOn = false
                    settings.reverbOn = false
                    settings.lofiOn = false
                    settings.muffleOn = false
                    settings.vocalCutOn = false
                    settings.wideOn = false
                    settings.pitchOn = false
                }
            }
            .buttonStyle(PillButtonStyle())
            .disabled(covering.isEmpty)
        }
        Row(tr("What limits it now"), detail: limit) { EmptyView() }
    }
}

/// For AirPods that cancel noise themselves: that is the real thing, and it is switched on in System Settings.
private struct RealNoiseCancellingRow: View {
    @ObservedObject private var list = OutputDeviceList.shared

    private var canCancel: Bool {
        guard let name = list.devices.first(where: { $0.id == list.current })?.name.lowercased() else { return false }
        return name.contains("airpods pro") || name.contains("airpods max")
    }

    var body: some View {
        if canCancel {
            Row(
                tr("Noise cancelling on your AirPods"),
                detail: tr("Your AirPods can really cancel noise, which does far more than covering it. macOS lets only System Settings switch it on: click your AirPods in the sidebar there and choose Noise Cancellation.")
            ) {
                Button(tr("Open System Settings")) {
                    if let url = URL(string: "x-apple.systempreferences:") { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(PillButtonStyle())
            }
        }
    }
}

/// The noise card: how far the quiet parts are lifted, and the sound underneath.
private struct BlockNoiseControls: View {
    @Binding var settings: AudioEffectSettings

    private func title(_ sound: BackgroundSound) -> String {
        switch sound {
        case .off: return tr("None")
        case .brown: return tr("Brown noise")
        case .pink: return tr("Pink noise")
        case .rain: return tr("Rain")
        }
    }

    private var note: String {
        switch settings.background {
        case .off: return tr("Pick a sound to play under your music. It hides voices and hum better than the lift alone.")
        case .brown: return tr("Deep and soft, like a plane cabin. Good against hum and traffic. It keeps playing when the music stops.")
        case .pink: return tr("Even and airy, like a waterfall. Good against voices. It keeps playing when the music stops.")
        case .rain: return tr("Steady light rain. Good against voices and typing. It keeps playing when the music stops.")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LabeledSlider(title: tr("Lift the quiet parts"), text: String(format: "%.0f%%", settings.quietLift * 100)) {
                LBSlider(value: $settings.quietLift, range: 0...1, step: 0.05)
            }
            Text(tr("Background sound"))
                .font(.system(size: 12.5))
                .foregroundStyle(UI.textPrimary)
            WrapLayout(spacing: 7) {
                ForEach(BackgroundSound.allCases, id: \.self) { sound in
                    ChipButton(title: title(sound), selected: settings.background == sound) {
                        withAnimation(.lbOut(0.2)) { settings.background = sound }
                    }
                }
            }
            if settings.background != .off {
                LabeledSlider(title: tr("How loud"), text: String(format: "%.0f%%", settings.backgroundLevel * 100)) {
                    LBSlider(value: $settings.backgroundLevel, range: 0...1, step: 0.05)
                }
            }
            Text(note)
                .font(.system(size: 11.5))
                .foregroundStyle(UI.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private extension SongKey {
    /// "A minor"
    var title: String {
        String(format: minor ? tr("%@ minor") : tr("%@ major"), MusicalKey.name(tonic))
    }
}

/// The pitch card: a number of steps, or a key that every song is moved to.
private struct PitchControls: View {
    @Binding var settings: AudioEffectSettings
    @ObservedObject private var effects = SoundEffects.shared

    private var steps: Int { Int(settings.pitchSemitones.rounded()) }

    private var songNote: String {
        guard let key = effects.songKey else {
            return effects.findingKey
                ? tr("Listening for this song's key. It usually takes a few seconds, and until then the song plays as it is.")
                : tr("Play a song and LyricBar works out its key by listening.")
        }
        let move = effects.semitones
        let now = key.shifted(by: move)
        var text = move == 0
            ? String(format: tr("This song: %@, played as it is."), key.title)
            : String(format: tr("This song: %1$@, now played in %2$@ (%3$@)."), key.title, now.title, MusicalKey.signed(move))
        if settings.pitchToKey, key.minor {
            text += " " + String(format: tr("A minor song stays minor: %1$@ has the same notes as %2$@."), now.title, SongKey(tonic: now.scale, minor: false).title)
        }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SegmentedPicker(
                selection: $settings.pitchToKey,
                options: [(value: false, title: tr("By steps")), (value: true, title: tr("To a key"))]
            )
            if settings.pitchToKey {
                Text(tr("Play every song in"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(UI.textPrimary)
                WrapLayout(spacing: 7) {
                    ForEach(0..<12, id: \.self) { note in
                        ChipButton(title: SongKey(tonic: note, minor: false).title, selected: settings.pitchKey == note) {
                            withAnimation(.lbOut(0.2)) { settings.pitchKey = note }
                        }
                    }
                }
            } else {
                WrapLayout(spacing: 7) {
                    ForEach([-4, -3, -2, -1, 1, 2], id: \.self) { n in
                        ChipButton(title: MusicalKey.signed(n), selected: steps == n) {
                            withAnimation(.lbOut(0.2)) { settings.pitchSemitones = Double(n) }
                        }
                    }
                }
                LabeledSlider(title: tr("Semitones"), text: MusicalKey.signed(steps)) {
                    LBSlider(value: $settings.pitchSemitones, range: AudioEffectSettings.semitonesRange, step: 1)
                }
            }
            Text(songNote)
                .font(.system(size: 11.5))
                .foregroundStyle(UI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            SongKeyRow()
        }
    }
}

/// What the bass boost does on the output in use.
private struct BassNote: View {
    @ObservedObject private var list = OutputDeviceList.shared

    var body: some View {
        Text(list.current.map(OutputDevices.isOwnSpeaker) == true
            ? tr("Tuned for your Mac's own speakers. They cannot play the deepest notes, so overtones are added that let you hear them. Headphones go deeper.")
            : tr("Tuned for headphones and bigger speakers."))
            .font(.system(size: 11.5))
            .foregroundStyle(UI.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The key of the song playing: how it was found, and the way to put it right.
private struct SongKeyRow: View {
    @ObservedObject private var effects = SoundEffects.shared

    private var keyOptions: [(value: Int, title: String)] {
        [(value: -1, title: tr("Found by listening"))]
            + (0..<12).map { (value: $0, title: SongKey(tonic: $0, minor: false).title) }
            + (0..<12).map { (value: $0 + 12, title: SongKey(tonic: $0, minor: true).title) }
    }

    private var chosenKey: Binding<Int> {
        Binding(
            get: { effects.songKey.map { $0.byHand ? $0.tonic + ($0.minor ? 12 : 0) : -1 } ?? -1 },
            set: { effects.setSongKey($0 < 0 ? nil : SongKey(tonic: $0 % 12, minor: $0 >= 12, byHand: true)) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !effects.otherKeys.isEmpty, effects.songKey?.byHand != true {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("Sounds wrong? It could also be"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(UI.textPrimary)
                    WrapLayout(spacing: 7) {
                        ForEach(effects.otherKeys, id: \.scale) { key in
                            ChipButton(title: key.title, selected: false) {
                                effects.setSongKey(SongKey(tonic: key.tonic, minor: key.minor, byHand: true))
                            }
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                Text(tr("This song is in"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(UI.textPrimary)
                MenuPicker(selection: chosenKey, options: keyOptions, width: 170)
                    .disabled(effects.songKey == nil && !effects.findingKey)
                Spacer(minLength: 0)
            }
        }
    }
}

/// Which voice sings along, and how loud.
private struct HarmonyControls: View {
    @Binding var settings: AudioEffectSettings
    @ObservedObject private var effects = SoundEffects.shared

    private func title(_ voice: HarmonyVoice) -> String {
        switch voice {
        case .thirdAbove: return tr("Third above")
        case .thirdBelow: return tr("Third below")
        case .fifthAbove: return tr("Fifth above")
        case .octaveAbove: return tr("Octave up")
        case .octaveBelow: return tr("Octave down")
        case .choir: return tr("Choir")
        }
    }

    private var note: String {
        guard settings.harmony.needsKey else { return tr("Always the same distance from the singer.") }
        guard let key = effects.songKey else { return tr("It goes by the notes it hears until LyricBar knows this song's key, usually after a few seconds.") }
        return String(format: tr("It follows the notes of this song's key: %@."), key.title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WrapLayout(spacing: 7) {
                ForEach(HarmonyVoice.allCases, id: \.self) { voice in
                    ChipButton(title: title(voice), selected: settings.harmony == voice) {
                        withAnimation(.lbOut(0.2)) { settings.harmony = voice }
                    }
                }
            }
            LabeledSlider(title: tr("How loud it sings"), text: String(format: "%.0f%%", settings.harmonyAmount * 100)) {
                LBSlider(value: $settings.harmonyAmount, range: 0.1...1, step: 0.05)
            }
            Text(note)
                .font(.system(size: 11.5))
                .foregroundStyle(UI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            // With Pitch set to a key the same row is in its card.
            if settings.harmony.needsKey, !settings.pitchOn { SongKeyRow() }
        }
    }
}

private struct LabeledSlider<Control: View>: View {
    let title: String
    let text: String
    let control: Control

    init(title: String, text: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.text = text
        self.control = control()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(UI.textPrimary)
                Spacer(minLength: 8)
                Text(text)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(UI.textSecondary)
            }
            control
        }
    }
}

// MARK: - Presets

private struct PresetChips: View {
    @Binding var settings: AudioEffectSettings

    private var current: EQPreset? { EQPreset.matching(settings.gains) }

    var body: some View {
        WrapLayout(spacing: 7) {
            ForEach(EQPreset.allCases, id: \.self) { preset in
                chip(Self.title(of: preset), selected: current == preset) {
                    withAnimation(.lbOut(0.28)) { settings.gains = preset.gains }
                }
            }
            if current == nil {
                chip(HeadphoneTuning.matching(settings.gains)?.name ?? tr("Custom"), selected: true) {}
                    .allowsHitTesting(false)
            }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        ChipButton(title: title, selected: selected, action: action)
    }

    static func title(of preset: EQPreset) -> String {
        switch preset {
        case .flat: return tr("Flat")
        case .treble: return tr("Treble boost")
        case .vocal: return tr("Vocal")
        case .rock: return tr("Rock")
        case .electronic: return tr("Electronic")
        case .loudness: return tr("Loudness")
        case .pop: return tr("Pop")
        case .acoustic: return tr("Acoustic")
        }
    }
}

private struct ChipButton: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? UI.accentInk : UI.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(selected ? UI.accent : UI.ink.opacity(hovering ? 0.07 : 0)))
                .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(selected ? Color.clear : UI.ink.opacity(hovering ? 0.42 : 0.26), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: UI.radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.lbOut(0.14), value: hovering)
        .animation(.lbOut(0.2), value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Starting points for the reverb.
private enum ReverbPreset: CaseIterable {
    case room, hall, cathedral

    var amount: Double {
        switch self {
        case .room: return 0.25
        case .hall: return 0.45
        case .cathedral: return 0.65
        }
    }

    var size: Double {
        switch self {
        case .room: return 0.15
        case .hall: return 0.55
        case .cathedral: return 1
        }
    }

    var title: String {
        switch self {
        case .room: return tr("Small room")
        case .hall: return tr("Hall")
        case .cathedral: return tr("Cathedral")
        }
    }

    func matches(_ settings: AudioEffectSettings) -> Bool {
        abs(settings.reverbAmount - amount) < 0.03 && abs(settings.reverbSize - size) < 0.03
    }
}

/// Lays its children out in rows, starting a new row when one is full.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > limit {
                x = 0
                y += row + spacing
                row = 0
            }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: widest, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += row + spacing
                row = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

// MARK: - The curve

/// The equalizer as a picture: the curve the sound is changed by, drawn from the same filter
/// maths the sound goes through, with a dot on each band to drag up or down.
private struct EQGraph: View {
    @Binding var settings: AudioEffectSettings
    @State private var active: Int?

    private let height: CGFloat = 200
    private let topPad: CGFloat = 12
    private let bottomPad: CGFloat = 24
    private let leftPad: CGFloat = 30
    private let rightPad: CGFloat = 10
    /// What the vertical axis spans, a little beyond the ±12 the bands go to.
    private let span = 13.0
    private let lowest = 20.0
    private let highest = 20_000.0
    private static let labels = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]

    private func plot(_ size: CGSize) -> CGRect {
        CGRect(x: leftPad, y: topPad, width: size.width - leftPad - rightPad, height: size.height - topPad - bottomPad)
    }

    private func x(_ frequency: Double, _ plot: CGRect) -> CGFloat {
        let t = (log10(frequency) - log10(lowest)) / (log10(highest) - log10(lowest))
        return plot.minX + plot.width * CGFloat(t)
    }

    private func y(_ decibels: Double, _ plot: CGRect) -> CGFloat {
        plot.midY - CGFloat(max(-span, min(span, decibels)) / span) * plot.height / 2
    }

    private func gain(at location: CGPoint, _ plot: CGRect) -> Double {
        let raw = Double((plot.midY - location.y) / (plot.height / 2)) * span
        return (max(-12, min(12, raw)) * 2).rounded() / 2
    }

    private func nearestBand(to location: CGPoint, _ plot: CGRect) -> Int {
        var best = 0
        var distance = CGFloat.infinity
        for band in 0..<AudioEffectSettings.bandCount {
            let d = abs(x(AudioEffectSettings.frequencies[band], plot) - location.x)
            if d < distance {
                distance = d
                best = band
            }
        }
        return best
    }

    var body: some View {
        GeometryReader { geo in
            let area = plot(geo.size)
            Canvas { context, size in
                draw(context, size, area)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let band = active ?? nearestBand(to: value.startLocation, area)
                        active = band
                        let target = gain(at: value.location, area)
                        guard settings.gains[band] != target else { return }
                        var next = settings
                        next.gains[band] = target
                        settings = next.clamped()
                    }
                    .onEnded { _ in active = nil }
            )
        }
        .frame(height: height)
        .accessibilityRepresentation {
            HStack {
                ForEach(0..<AudioEffectSettings.bandCount, id: \.self) { band in
                    Slider(value: bandBinding(band), in: -12...12, step: 0.5)
                        .accessibilityLabel(String(format: tr("%@ Hz"), Self.labels[band]))
                }
            }
        }
    }

    private func bandBinding(_ band: Int) -> Binding<Double> {
        Binding(
            get: { settings.gains[band] },
            set: { value in
                var next = settings
                next.gains[band] = value
                settings = next.clamped()
            }
        )
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ area: CGRect) {
        let dim = UI.textTertiary
        // Level lines.
        for level in [-12.0, -6.0, 0.0, 6.0, 12.0] {
            var line = Path()
            line.move(to: CGPoint(x: area.minX, y: y(level, area)))
            line.addLine(to: CGPoint(x: area.maxX, y: y(level, area)))
            context.stroke(line, with: .color(UI.ink.opacity(level == 0 ? 0.16 : 0.06)), lineWidth: 1)
            let text = level == 0 ? "0" : (level > 0 ? "+\(Int(level))" : "\u{2212}\(Int(-level))")
            context.draw(
                Text(text).font(.system(size: 9.5)).foregroundColor(dim),
                at: CGPoint(x: area.minX - 8, y: y(level, area)),
                anchor: .trailing
            )
        }
        // One faint line and label for each band.
        for band in 0..<AudioEffectSettings.bandCount {
            let px = x(AudioEffectSettings.frequencies[band], area)
            var line = Path()
            line.move(to: CGPoint(x: px, y: area.minY))
            line.addLine(to: CGPoint(x: px, y: area.maxY))
            context.stroke(line, with: .color(UI.ink.opacity(active == band ? 0.14 : 0.05)), lineWidth: 1)
            context.draw(
                Text(Self.labels[band]).font(.system(size: 10)).foregroundColor(active == band ? UI.textPrimary : UI.textSecondary),
                at: CGPoint(x: px, y: area.maxY + 13),
                anchor: .center
            )
        }

        // The curve.
        let steps = 160
        var curve = Path()
        var points: [CGPoint] = []
        for i in 0...steps {
            let f = lowest * pow(highest / lowest, Double(i) / Double(steps))
            points.append(CGPoint(x: x(f, area), y: y(settings.equalizerResponse(at: f), area)))
        }
        curve.move(to: points[0])
        for point in points.dropFirst() { curve.addLine(to: point) }
        var fill = curve
        fill.addLine(to: CGPoint(x: area.maxX, y: y(0, area)))
        fill.addLine(to: CGPoint(x: area.minX, y: y(0, area)))
        fill.closeSubpath()
        context.fill(
            fill,
            with: .linearGradient(
                Gradient(colors: [UI.accent.opacity(0.30), UI.accent.opacity(0.03)]),
                startPoint: CGPoint(x: 0, y: area.minY),
                endPoint: CGPoint(x: 0, y: area.maxY)
            )
        )
        context.stroke(curve, with: .color(UI.accent), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

        // A dot on each band, where its gain is.
        for band in 0..<AudioEffectSettings.bandCount {
            let center = CGPoint(x: x(AudioEffectSettings.frequencies[band], area), y: y(settings.gains[band], area))
            let r: CGFloat = active == band ? 7 : 5
            let dot = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            context.fill(Path(ellipseIn: dot.boundingRect.insetBy(dx: -4, dy: -4)), with: .color(UI.accent.opacity(active == band ? 0.25 : 0)))
            context.fill(dot, with: .color(Color.white))
            context.stroke(dot, with: .color(UI.accent), lineWidth: 2)
        }

        // While one is being dragged, what it is set to.
        if let band = active {
            let gainText = settings.gains[band] == 0 ? "0 dB" : String(format: "%+.1f dB", settings.gains[band])
            let center = CGPoint(x: x(AudioEffectSettings.frequencies[band], area), y: y(settings.gains[band], area))
            let tag = CGRect(x: min(max(center.x - 30, area.minX), area.maxX - 60), y: max(center.y - 34, 0), width: 60, height: 20)
            context.fill(Path(roundedRect: tag, cornerRadius: 6), with: .color(UI.accent))
            context.draw(
                Text(gainText).font(.system(size: 10.5, weight: .semibold)).foregroundColor(UI.accentInk),
                at: CGPoint(x: tag.midX, y: tag.midY),
                anchor: .center
            )
        }
    }
}

// MARK: - 8D

/// The listener from above with the sound circling it, at the speed and width it is set to.
private struct OrbitView: View {
    let seconds: Double
    let depth: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                draw(context, size, time: timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, time: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let outer = min(size.width, size.height) / 2 - 8
        let radius = outer * CGFloat(0.35 + 0.65 * depth)
        let turn = reduceMotion ? 0.12 : (time / max(seconds, 1)).truncatingRemainder(dividingBy: 1)
        let angle = turn * 2 * Double.pi

        // The path it takes.
        let ring = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        context.stroke(ring, with: .color(UI.ink.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

        // A fading trail behind the dot.
        for i in 1...18 {
            let back = angle - Double(i) * 0.045
            let p = CGPoint(x: center.x + radius * CGFloat(sin(back)), y: center.y - radius * CGFloat(cos(back)))
            let r = 4.5 - CGFloat(i) * 0.15
            context.fill(
                Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                with: .color(UI.accent.opacity(0.32 * (1 - Double(i) / 19)))
            )
        }

        // The listener: a head seen from above, nose to the front (up), an ear on each side.
        let head = Path(ellipseIn: CGRect(x: center.x - 13, y: center.y - 14, width: 26, height: 28))
        context.fill(head, with: .color(UI.ink.opacity(0.14)))
        context.stroke(head, with: .color(UI.ink.opacity(0.32)), lineWidth: 1)
        var nose = Path()
        nose.move(to: CGPoint(x: center.x - 4, y: center.y - 13))
        nose.addLine(to: CGPoint(x: center.x, y: center.y - 20))
        nose.addLine(to: CGPoint(x: center.x + 4, y: center.y - 13))
        context.stroke(nose, with: .color(UI.ink.opacity(0.32)), lineWidth: 1)
        for side in [-1.0, 1.0] {
            let ear = Path(ellipseIn: CGRect(x: center.x + CGFloat(side) * 13 - 2.5, y: center.y - 5, width: 5, height: 10))
            context.fill(ear, with: .color(UI.ink.opacity(0.28)))
        }

        // The sound itself.
        let dot = CGPoint(x: center.x + radius * CGFloat(sin(angle)), y: center.y - radius * CGFloat(cos(angle)))
        context.fill(
            Path(ellipseIn: CGRect(x: dot.x - 11, y: dot.y - 11, width: 22, height: 22)),
            with: .color(UI.accent.opacity(0.22))
        )
        context.fill(Path(ellipseIn: CGRect(x: dot.x - 5.5, y: dot.y - 5.5, width: 11, height: 11)), with: .color(UI.accent))
    }
}
