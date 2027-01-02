// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import LyricBarCore
import SwiftUI

// MARK: - Picking a sound, from wherever it is done

extension Preferences {
    /// The saved sound that is in use, changed or not.
    var soundProfileInUse: SoundProfile? { audioEffects.isOn ? soundProfiles.current : nil }

    /// What the sound in use is called, or nil when none is heard.
    var soundName: String? {
        guard audioEffects.isHeard else { return nil }
        return soundProfileInUse?.name ?? SoundLook.matching(audioEffects)?.title ?? tr("Your own")
    }
}

extension PreferencesStore {
    func pick(_ look: SoundLook) {
        var next = look.settings
        // Whether the volume is kept steady is the person's own choice, not part of a look.
        next.keepVolume = prefs.audioEffects.keepVolume
        prefs.soundProfiles.leave()
        prefs.audioEffects = next
    }

    func pickSoundProfile(_ id: String) {
        guard let settings = prefs.soundProfiles.pick(id) else { return }
        prefs.audioEffects = settings
    }

    func switchSoundOff() {
        prefs.soundProfiles.leave()
        prefs.audioEffects.switchAllOff()
    }
}

// MARK: - On the Sound page

/// The sounds somebody saved: a tap to hear one, and what can be done with it right below.
struct SoundProfilesSection: View {
    @ObservedObject var store: PreferencesStore

    private enum Naming: Equatable {
        case new
        case renaming(String)
    }

    @State private var naming: Naming?
    @State private var name = ""
    @State private var removed: (profile: SoundProfile, place: Int)?

    private var profiles: SoundProfiles { store.prefs.soundProfiles }
    private var settings: AudioEffectSettings { store.prefs.audioEffects }

    var body: some View {
        let inUse = store.prefs.soundProfileInUse
        VStack(alignment: .leading, spacing: 12) {
            TableLabel(tr("Your profiles"))
            if !profiles.all.isEmpty || settings.isOn {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 10)], alignment: .leading, spacing: 10) {
                    ForEach(profiles.all) { one in
                        SoundProfileCard(
                            name: one.name,
                            detail: inUse?.id == one.id && profiles.isChanged(settings) ? tr("Changed, not saved") : one.settings.parts.joined(separator: ", "),
                            selected: inUse?.id == one.id
                        ) { withAnimation(.lbOut(0.28)) { tap(one, inUse: inUse) } }
                    }
                    if inUse == nil, settings.isOn, naming == nil {
                        SoundProfileCard(name: tr("Save this sound…"), detail: settings.parts.joined(separator: ", "), selected: false, isNew: true) { start(.new, with: "") }
                    }
                }
            }
            if let naming {
                nameField(naming)
            } else {
                actions(inUse)
            }
            if let note = note(inUse) {
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(UI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsAnchor(tr("Your profiles"))
    }

    private func tap(_ one: SoundProfile, inUse: SoundProfile?) {
        naming = nil
        // A second tap takes it off again; changes not saved yet are not thrown away that easily.
        if inUse?.id == one.id, !settings.paused {
            if !profiles.isChanged(settings) { store.switchSoundOff() }
        } else if inUse?.id == one.id {
            store.prefs.audioEffects.paused = false
        } else {
            store.pickSoundProfile(one.id)
        }
    }

    private func note(_ inUse: SoundProfile?) -> String? {
        if inUse != nil { return nil }
        if settings.isOn { return tr("Keep the sound you hear now under a name, such as Movies or Loud music. One tap brings all of it back, here or from the menu bar.") }
        if profiles.all.isEmpty { return tr("Pick a quick look or make your own sound below, then save it here under a name, such as Movies or Loud music.") }
        return tr("Tap one to hear it. They are in the menu bar too.")
    }

    @ViewBuilder
    private func actions(_ inUse: SoundProfile?) -> some View {
        if let inUse {
            HStack(spacing: 18) {
                if profiles.isChanged(settings) {
                    QuietButton(title: tr("Save changes"), isStrong: true) { withAnimation(.lbOut(0.28)) { store.prefs.soundProfiles.update(with: settings) } }
                    QuietButton(title: tr("Undo changes")) { withAnimation(.lbOut(0.28)) { store.pickSoundProfile(inUse.id) } }
                    QuietButton(title: tr("Save as new…")) { start(.new, with: "") }
                } else {
                    QuietButton(title: tr("Rename…")) { start(.renaming(inUse.id), with: inUse.name) }
                    QuietButton(title: tr("Delete")) { withAnimation(.lbOut(0.28)) { removed = store.prefs.soundProfiles.remove(inUse.id) } }
                }
            }
        } else if let gone = removed {
            QuietButton(title: String(format: tr("Bring “%@” back"), gone.profile.name), isStrong: true) {
                withAnimation(.lbOut(0.28)) {
                    store.prefs.soundProfiles.put(back: gone.profile, at: gone.place)
                    removed = nil
                }
            }
        }
    }

    private func nameField(_ naming: Naming) -> some View {
        HStack(spacing: 8) {
            SoundNameField(text: $name, done: { finish(naming) }, cancel: { self.naming = nil })
            Button(tr("Save")) { finish(naming) }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button(tr("Cancel")) { self.naming = nil }
                .buttonStyle(PillButtonStyle())
        }
    }

    private func start(_ what: Naming, with text: String) {
        name = text
        naming = what
    }

    private func finish(_ naming: Naming) {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        withAnimation(.lbOut(0.28)) {
            switch naming {
            case .new: store.prefs.soundProfiles.save(settings, as: name)
            case .renaming(let id): store.prefs.soundProfiles.rename(id, to: name)
            }
            self.naming = nil
            removed = nil
        }
    }
}

/// One saved sound, with what is in it; or the place where the next one goes.
private struct SoundProfileCard: View {
    let name: String
    let detail: String
    let selected: Bool
    var isNew = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if isNew {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(UI.textSecondary)
                    }
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(UI.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(UI.accent)
                    }
                }
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(UI.textSecondary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(UI.ink.opacity(selected ? 0.1 : (hovering ? 0.06 : (isNew ? 0 : 0.03)))))
            .overlay(shape.strokeBorder(selected ? UI.accent.opacity(0.7) : UI.ink.opacity(hovering ? 0.34 : 0.18), style: StrokeStyle(lineWidth: 1, dash: isNew ? [4, 4] : [])))
            .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .animation(.lbOut(0.14), value: hovering)
        .help(selected ? tr("Tap it again to take it off.") : detail)
        .accessibilityLabel("\(name), \(detail)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Something to do with what is above it: plain words, so it is not taken for one more thing to pick.
private struct QuietButton: View {
    let title: String
    var isStrong = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: isStrong ? .semibold : .medium))
                .foregroundStyle(isStrong || hovering ? UI.textPrimary : UI.textSecondary)
                .underline(hovering)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Where a saved sound gets its name. Ready to type in at once; Return saves, Esc leaves.
private struct SoundNameField: View {
    @Binding var text: String
    let done: () -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
        TextField(tr("Movies"), text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .foregroundStyle(UI.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(width: 210)
            .background(shape.fill(UI.surface))
            .overlay(shape.strokeBorder(focused ? UI.accent.opacity(0.75) : UI.ink.opacity(0.09), lineWidth: focused ? 1.5 : 1))
            .focused($focused)
            .onSubmit(done)
            .onExitCommand(perform: cancel)
            .accessibilityLabel(tr("Name of the sound"))
            .onAppear { focused = true }
    }
}

extension AudioEffectSettings {
    /// What is switched on, by the names on the Sound page.
    var parts: [String] {
        var out: [String] = []
        if bassOn { out.append(tr("Bass boost")) }
        if equalizerOn { out.append(tr("Equalizer")) }
        if lofiOn { out.append(tr("Lo-fi")) }
        if muffleOn { out.append(tr("Muffled")) }
        if surroundOn { out.append(tr("Surround")) }
        if wideOn { out.append(tr("Wider sound")) }
        if reverbOn { out.append(tr("Reverb")) }
        if eightDOn { out.append(tr("8D audio")) }
        if voiceOn { out.append(tr("Clear voices")) }
        if vocalCutOn { out.append(tr("Vocal remover")) }
        if harmonyOn { out.append(tr("Harmony")) }
        if pitchOn { out.append(tr("Pitch")) }
        if nightOn { out.append(tr("Late night")) }
        if blockNoiseOn { out.append(tr("Block out noise")) }
        return out
    }
}

// MARK: - In the player panel

/// The same choices as a menu.
struct SoundMenuItems: View {
    @ObservedObject var store: PreferencesStore
    let openSettings: () -> Void

    var body: some View {
        let prefs = store.prefs
        let inUse = prefs.soundProfileInUse
        let look = inUse == nil ? SoundLook.matching(prefs.audioEffects) : nil
        if prefs.audioEffects.isOn {
            Toggle(tr("Sound Effects"), isOn: Binding(get: { prefs.audioEffects.isHeard }, set: { store.prefs.audioEffects.paused = !$0 }))
            Divider()
        }
        if !prefs.soundProfiles.all.isEmpty {
            Section(tr("Your profiles")) {
                ForEach(prefs.soundProfiles.all) { one in
                    Toggle(one.name, isOn: Binding(get: { inUse?.id == one.id }, set: { $0 ? store.pickSoundProfile(one.id) : store.switchSoundOff() }))
                }
            }
        }
        Section(tr("For films, shows and games")) { looks(SoundLook.forWatching, active: look) }
        Section(tr("For music")) { looks(SoundLook.forMusic, active: look) }
        Divider()
        Button(tr("Sound Settings…"), action: openSettings)
    }

    private func looks(_ looks: [SoundLook], active: SoundLook?) -> some View {
        ForEach(looks, id: \.self) { look in
            Toggle(look.title, isOn: Binding(get: { active == look }, set: { $0 ? store.pick(look) : store.switchSoundOff() }))
        }
    }
}
