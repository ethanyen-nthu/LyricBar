// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

/// What the drop-down panel can ask the app to do. The menu bar controller closes the panel
/// first for every one of them that opens something else.
struct PlayerPanelActions {
    var showMenu: () -> Void = {}
    var openSettings: () -> Void = {}
    var openSound: () -> Void = {}
    var toggleFullScreen: () -> Void = {}
    var timeLyrics: () -> Void = {}
    var findLyrics: () -> Void = {}
    var anotherVersion: () -> Void = {}
    var importLyrics: () -> Void = {}
    var reloadLyrics: () -> Void = {}
    var allowAccess: () -> Void = {}
    var installUpdate: () -> Void = {}
}

extension LyricsController {
    /// The song and a line under it, or what is missing: the same words the menu's first lines use.
    var panelHeadline: (title: String, subtitle: String) {
        if let snap = snapshot {
            return (snap.title, snap.artist.isEmpty ? statusText : "\(snap.artist) · \(statusText)")
        }
        if !playerRunning {
            return (String(format: tr("%@ isn't running"), playerName), String(format: tr("Open %@ to see lyrics"), playerName))
        }
        if playerReadFailed {
            return (String(format: tr("Can't read %@"), playerName), tr("Copy diagnostics in About"))
        }
        return (tr("Nothing playing"), String(format: tr("Press play in %@"), playerName))
    }
}

/// The panel that drops down from the menu bar icon: the song, play, pause, next and back, where
/// it is, the lyrics as they go by, a way to move their timing, and the switches used most.
struct PlayerPanelView: View {
    static let size = CGSize(width: 340, height: 510)

    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore
    let actions: PlayerPanelActions

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                PanelHeader(controller: controller)
                PanelNotices(controller: controller, store: store, actions: actions)
                PanelTransport(controller: controller)
                PanelProgress(controller: controller)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 10)

            Divider().opacity(0.6)
            PanelLyrics(controller: controller, store: store)
            Divider().opacity(0.6)

            if let seconds = controller.introSuggestion {
                HStack(spacing: 8) {
                    Text(String(format: tr("Intro? Lyrics may be %ld s early."), seconds))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Button(tr("Shift later")) { controller.applyIntroSuggestion() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .accentForeground()
                    Button(tr("Not now")) { controller.dismissIntroSuggestion() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.top, 9)
            }
            PanelSync(controller: controller, store: store)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
            Divider().opacity(0.6)
            PanelFooter(store: store, controller: controller, actions: actions)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .appTheme(store.prefs)
    }
}

// MARK: - Song

private struct PanelHeader: View {
    @ObservedObject var controller: LyricsController

    var body: some View {
        let headline = controller.panelHeadline
        HStack(spacing: 12) {
            cover
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: UI.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
            VStack(alignment: .leading, spacing: 3) {
                Text(headline.title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text(headline.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var cover: some View {
        if let image = controller.artwork, controller.snapshot != nil {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                Color.primary.opacity(0.08)
                Image(systemName: "music.note")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Things that stop the song or the lyrics from working, with the button that fixes them.
private struct PanelNotices: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore
    let actions: PlayerPanelActions

    var body: some View {
        VStack(spacing: 6) {
            if controller.accessMissing && controller.playerRunning {
                notice(String(format: tr("Allow Access to %@…"), controller.playerName), symbol: "lock.open", action: actions.allowAccess)
            }
            if let other = controller.otherPlayingApp, controller.snapshot?.isPlaying != true {
                notice(String(format: tr("Follow %@, it's playing"), other.displayName), symbol: "music.note") { store.prefs.musicApp = other }
            }
            if let version = Updater.shared.availableVersion {
                notice(String(format: tr("Update to %@…"), version), symbol: "arrow.down.circle", action: actions.installUpdate)
            }
            if let reason = controller.hiddenReason(prefs: store.prefs) {
                Text(reason)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                if controller.waitsForFullScreen(prefs: store.prefs) {
                    notice(tr("Always show it"), symbol: "eye") { store.prefs.topBarOnlyWhenMenuBarHidden = false }
                }
            }
        }
    }

    private func notice(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(Color.accentColor.opacity(0.16)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

// MARK: - Controls

private struct PanelTransport: View {
    @ObservedObject var controller: LyricsController

    var body: some View {
        let playing = controller.snapshot?.isPlaying == true
        HStack(spacing: 26) {
            Button { controller.skip(forward: false) } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 17))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!controller.canSkip)
            .help(tr("Previous song"))
            .accessibilityLabel(tr("Previous song"))

            Button { controller.togglePlayPause() } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 19))
                    .foregroundStyle(UI.accentInk)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(UI.accent))
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!controller.canControlPlayback)
            .keyboardShortcut(.space, modifiers: [])
            .help(playing ? tr("Pause") : tr("Play"))
            .accessibilityLabel(playing ? tr("Pause") : tr("Play"))

            Button { controller.skip(forward: true) } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 17))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!controller.canSkip)
            .help(tr("Next song"))
            .accessibilityLabel(tr("Next song"))
        }
        .foregroundStyle(.primary)
        .opacity(controller.canControlPlayback ? 1 : 0.45)
        .frame(maxWidth: .infinity)
    }
}

private struct PanelProgress: View {
    @ObservedObject var controller: LyricsController
    @State private var dragging: Double?

    private func fraction(at x: CGFloat, in width: CGFloat) -> Double {
        width > 0 ? min(max(Double(x / width), 0), 1) : 0
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let snap = controller.snapshot
            let duration = max(snap?.duration ?? 0, 0)
            let played = snap.map { min(max($0.position(at: ProcessInfo.processInfo.systemUptime), 0), duration) } ?? 0
            let shown = dragging.map { PlaybackClock.time(atFraction: $0, duration: duration) } ?? played
            let filled = dragging ?? PlaybackClock.fraction(position: played, duration: duration)
            let readout = PlaybackClock.readout(position: shown, duration: duration)
            let usable = controller.canControlPlayback && duration > 0

            VStack(spacing: 3) {
                GeometryReader { box in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.15)).frame(height: 4)
                        Capsule().fill(UI.accent).frame(width: box.size.width * CGFloat(filled), height: 4)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { dragging = fraction(at: $0.location.x, in: box.size.width) }
                            .onEnded { value in
                                let target = fraction(at: value.location.x, in: box.size.width)
                                dragging = nil
                                controller.seek(toFraction: target)
                            }
                    )
                }
                .frame(height: 16)
                .allowsHitTesting(usable)
                .accessibilityElement()
                .accessibilityLabel(tr("Song position"))
                .accessibilityValue(readout.played)

                HStack {
                    Text(readout.played)
                    Spacer()
                    Text(readout.left)
                }
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
            .opacity(usable ? 1 : 0.45)
        }
    }
}

// MARK: - Lyrics

private struct PanelLyrics: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore

    var body: some View {
        if controller.lines.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: controller.status == .loading ? "ellipsis" : "text.alignleft")
                    .font(.system(size: 22))
                    .foregroundStyle(.tertiary)
                Text(controller.placeholder ?? controller.statusText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            lyricList
        }
    }

    private var lyricList: some View {
        let canSeek = controller.status == .synced && !controller.demoMode
        return ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(controller.lines.enumerated()), id: \.offset) { index, line in
                        PanelLine(
                            text: line.text,
                            translation: store.prefs.translateLyrics ? controller.translations[index] : nil,
                            isCurrent: controller.currentIndex == index,
                            canSeek: canSeek
                        ) { controller.seekToLine(index) }
                            .id(index)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 60)
            }
            .onAppear {
                if let index = controller.currentIndex { proxy.scrollTo(index, anchor: .center) }
            }
            .onChange(of: controller.currentIndex) { index in
                guard let index else { return }
                withAnimation(.lbInOut(0.3)) { proxy.scrollTo(index, anchor: .center) }
            }
        }
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.12),
                    .init(color: .black, location: 0.88),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

private struct PanelLine: View {
    let text: String
    let translation: String?
    let isCurrent: Bool
    let canSeek: Bool
    let jump: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: jump) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text.isEmpty ? "♪" : text)
                    .font(.system(size: 14.5, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.primary : Color.secondary.opacity(0.85))
                if let translation, !translation.isEmpty {
                    Text(translation)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondary.opacity(isCurrent ? 1 : 0.65))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(Color.primary.opacity(hovering && canSeek ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canSeek)
        .onHover { hovering = $0 }
        .animation(.lbOut(0.12), value: hovering)
    }
}

// MARK: - Timing

private struct PanelSync: View {
    @ObservedObject var controller: LyricsController
    /// Watched so the shift shown changes when it is moved.
    @ObservedObject var store: PreferencesStore

    var body: some View {
        let usable = controller.snapshot != nil && !controller.demoMode
        HStack(spacing: 6) {
            Button(controller.resyncPicking ? tr("Cancel resync") : tr("Resync")) {
                if controller.resyncPicking { controller.cancelResync() } else { controller.beginResync() }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .accentForeground()
            .help(tr("Lines the lyrics up with what you hear: click the line that is being sung."))
            Spacer(minLength: 6)
            if controller.currentTrackOffset != 0 || controller.currentTrackStretch != 1 {
                Button(tr("Reset")) { controller.resetTrackOffset() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .accentForeground()
                    .padding(.trailing, 4)
            }
            step("−0.5", help: tr("Lyrics Earlier (−0.5 s)")) { controller.nudgeOffset(by: -0.5) }
            Text(PlaybackClock.offsetText(controller.currentTrackOffset))
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .frame(minWidth: 46)
            step("+0.5", help: tr("Lyrics Later (+0.5 s)")) { controller.nudgeOffset(by: 0.5) }
        }
        .disabled(!usable)
        .opacity(usable ? 1 : 0.45)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Lyrics timing"))
    }

    private func step(_ label: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .frame(width: 44, height: 24)
                .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(Color.primary.opacity(0.09)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Switches and the rest

private struct PanelFooter: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController
    let actions: PlayerPanelActions

    var body: some View {
        HStack(spacing: 4) {
            toggle("text.alignleft", tr("Floating Lyrics"), isOn: store.prefs.showOverlay) { store.prefs.showOverlay.toggle() }
            toggle("rectangle.topthird.inset.filled", tr("Top Bar Lyrics"), isOn: store.prefs.showTopBar) { store.prefs.showTopBar.toggle() }
            toggle("display", tr("Full-Screen Lyrics"), isOn: false, action: actions.toggleFullScreen)
            soundMenu
            Spacer(minLength: 0)
            fixMenu
            button("gearshape", tr("Settings…"), action: actions.openSettings)
            button("ellipsis.circle", tr("All options"), action: actions.showMenu)
        }
    }

    /// Every saved sound and quick look, and the one switch for all effects.
    private var soundMenu: some View {
        let heard = store.prefs.audioEffects.isHeard
        return Menu {
            SoundMenuItems(store: store, openSettings: actions.openSound)
        } label: {
            Image(systemName: "waveform")
                .font(.system(size: 14))
                .foregroundStyle(heard ? UI.accentInk : Color.primary)
                .frame(width: 32, height: 30)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(heard ? UI.accentInk : Color.primary)
        .fixedSize()
        // A menu is only as large as its picture, whatever that is framed to.
        .frame(width: 32, height: 30)
        .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(heard ? UI.accent : Color.primary.opacity(0.08)))
        .help(tr("Sound"))
        .accessibilityLabel(tr("Sound"))
        .accessibilityValue(store.prefs.soundName ?? tr("Off"))
    }

    private var fixMenu: some View {
        Menu {
            Button(tr("Try Another Version"), action: actions.anotherVersion)
            Button(tr("Find Lyrics…"), action: actions.findLyrics)
            Button(tr("Time the Lyrics Yourself…"), action: actions.timeLyrics)
            Button(tr("Import Lyrics File…"), action: actions.importLyrics)
            Button(tr("Reload Lyrics"), action: actions.reloadLyrics)
            Divider()
            Button(tr("Lyrics Earlier (−5 s)")) { controller.nudgeOffset(by: -5) }
            Button(tr("Lyrics Later (+5 s)")) { controller.nudgeOffset(by: 5) }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 14))
                .foregroundStyle(Color.primary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(Color.primary)
        .fixedSize()
        .help(tr("Fix the Lyrics"))
        .accessibilityLabel(tr("Fix the Lyrics"))
    }

    private func toggle(_ symbol: String, _ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(isOn ? UI.accentInk : Color.primary)
                .frame(width: 32, height: 30)
                .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(isOn ? UI.accent : Color.primary.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func button(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .help(title)
        .accessibilityLabel(title)
    }
}
