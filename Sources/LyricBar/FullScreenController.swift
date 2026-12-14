// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import Combine
import LyricBarCore
import SwiftUI

/// A borderless window that covers one display and can take key presses.
final class FullScreenWindow: NSWindow {
    var onKey: ((NSEvent) -> Bool)?
    /// Drawn above the lock screen: it never takes keys or the mouse, so the password field keeps them.
    var isOverLockScreen = false

    override var canBecomeKey: Bool { !isOverLockScreen }
    override var canBecomeMain: Bool { !isOverLockScreen }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }
}

struct FullScreenActions {
    var close: () -> Void
    var moveTo: (String) -> Void
}

/// Opens, closes and feeds the full-screen lyrics window.
@MainActor
final class FullScreenController: NSObject {
    private let controller: LyricsController
    private let store: PreferencesStore
    private let art = FullScreenArtModel()
    private var window: FullScreenWindow?
    private var activity: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    var isShowing: Bool { window != nil }

    init(controller: LyricsController, store: PreferencesStore) {
        self.controller = controller
        self.store = store
        super.init()

        // The cover and its colours follow the song. A published value changes after the sink
        // runs, so read it on the next turn.
        controller.$artwork
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refreshArt() } }
            .store(in: &cancellables)
        controller.$snapshot
            .map { $0?.trackID }
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refreshArt() } }
            .store(in: &cancellables)
        store.$prefs
            .map(\.fullScreenUsesCover)
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.coverSettingChanged() } }
            .store(in: &cancellables)
    }

    func toggle() {
        if isShowing { hide() } else { show() }
    }

    /// `arranging` opens it with the parts outlined, ready to be dragged where the person wants them.
    func show(overLockScreen: Bool = false, arranging: Bool = false) {
        if arranging, window != nil, !overLockScreen { hide() }
        if let window {
            if !window.isOverLockScreen { window.makeKeyAndOrderFront(nil) }
            return
        }
        guard let screen = targetScreen() else { return }

        let w = FullScreenWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        // Above the menu bar and the Dock, so nothing frames the lyrics.
        w.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.backgroundColor = .black
        w.isOpaque = true
        w.hasShadow = false
        w.title = tr("Full-Screen Lyrics")
        if overLockScreen {
            w.level = .inLockScreenSpace
            w.collectionBehavior = .lyricPanel(overFullscreen: true)
            w.canBecomeVisibleWithoutLogin = true
            w.ignoresMouseEvents = true
            w.isOverLockScreen = true
            // A window in the ordinary layers sits under the lock screen; this moves it above.
            LockScreenSpace.shared.add(w)
        }

        let actions = FullScreenActions(
            close: { [weak self] in self?.hide() },
            moveTo: { [weak self] name in self?.move(toScreenNamed: name) }
        )
        let host = NSHostingView(rootView: FullScreenLiveView(controller: controller, store: store, art: art, actions: actions, arranging: arranging))
        host.frame = NSRect(origin: .zero, size: screen.frame.size)
        host.autoresizingMask = [.width, .height]
        w.contentView = host
        w.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        w.setFrame(screen.frame, display: true)
        window = w

        controller.setArtworkWanted(store.prefs.fullScreenUsesCover)
        refreshArt()
        beginKeepAwake()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.displaysChanged() }
        }

        if overLockScreen {
            w.orderFrontRegardless()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
        }
        EventLog.shared.note("full-screen lyrics\(overLockScreen ? " over the lock screen" : "") opened on \(screen.localizedName), style \(store.prefs.fullScreenStyle.rawValue)")
    }

    /// What the window server says about the window over the lock screen, for the report.
    func drawnReport() -> String {
        guard let w = window else { return "the full-screen window is not open" }
        return "full-screen window over the lock screen: drawn by the system \(WindowProbe.isOnScreen(w) ? "yes" : "NO"), level \(w.level.rawValue), layer above the lock screen: \(LockScreenSpace.shared.status), app is \(NSApp.activationPolicy() == .regular ? "regular (Dock icon)" : "accessory (no Dock icon)")"
    }

    func hide() {
        guard let w = window else { return }
        window = nil
        w.orderOut(nil)
        w.contentView = nil
        w.close()
        controller.setArtworkWanted(false)
        endKeepAwake()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    // MARK: Displays

    /// The display chosen in Settings, or the one the pointer is on.
    private func targetScreen() -> NSScreen? {
        let name = store.prefs.fullScreenDisplayName
        if !name.isEmpty, let match = NSScreen.screens.first(where: { $0.localizedName == name }) {
            return match
        }
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func move(toScreenNamed name: String) {
        store.prefs.fullScreenDisplayName = name
        guard let screen = targetScreen() else { return }
        window?.setFrame(screen.frame, display: true)
    }

    /// A display was plugged in or taken away: stay on a display that exists.
    private func displaysChanged() {
        guard let window, let screen = targetScreen() else { return }
        if window.frame != screen.frame { window.setFrame(screen.frame, display: true) }
    }

    // MARK: Cover

    private func refreshArt() {
        guard isShowing else { return }
        art.update(image: controller.artwork, trackID: controller.snapshot?.trackID)
    }

    private func coverSettingChanged() {
        guard isShowing else { return }
        controller.setArtworkWanted(store.prefs.fullScreenUsesCover)
        refreshArt()
    }

    // MARK: Keep the screen on

    private func beginKeepAwake() {
        guard store.prefs.fullScreenKeepAwake, activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .userInitiated],
            reason: "LyricBar full-screen lyrics"
        )
    }

    private func endKeepAwake() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    // MARK: Keys

    /// Esc closes. ← and → change the look; 1 to 4 pick one; M, C and I switch motion, clock
    /// and song info. Anything with ⌘, ⌃ or ⌥ is left to the system, except ⌘W.
    /// While the view is one that opening itself after a quiet spell put up, the key that wakes it
    /// only wakes it: it must not also change the look or the clock the person had set.
    var swallowsKeys = false

    private func handleKey(_ event: NSEvent) -> Bool {
        if swallowsKeys { return true }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let typed = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command, typed == "w" {
            hide()
            return true
        }
        guard flags.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch event.keyCode {
        case 53:
            hide()
            return true
        case 123:
            store.prefs.fullScreenStyle = store.prefs.fullScreenStyle.next(-1)
            return true
        case 124:
            store.prefs.fullScreenStyle = store.prefs.fullScreenStyle.next(1)
            return true
        default:
            break
        }
        switch typed {
        case "1": store.prefs.fullScreenStyle = .glow
        case "2": store.prefs.fullScreenStyle = .poster
        case "3": store.prefs.fullScreenStyle = .stage
        case "4": store.prefs.fullScreenStyle = .abstract
        case "m": store.prefs.fullScreenLively.toggle()
        case "c": store.prefs.fullScreenShowClock.toggle()
        case "i": store.prefs.fullScreenShowInfo.toggle()
        default: return false
        }
        return true
    }
}

// MARK: - The live view

/// Builds a scene from the player on every tick and draws it, with controls that appear
/// when the pointer moves and fade away after a few seconds.
struct FullScreenLiveView: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore
    let art: FullScreenArtModel
    let actions: FullScreenActions

    @State private var lastMove = Date()
    @State private var controlsVisible = true
    /// While true the parts are outlined and can be dragged.
    @State private var arranging: Bool
    /// The layout as it was when the drag began, and as it is while the drag goes on.
    @State private var dragBase: StageLayout?
    @State private var draft: StageLayout?

    init(controller: LyricsController, store: PreferencesStore, art: FullScreenArtModel, actions: FullScreenActions, arranging: Bool = false) {
        self.controller = controller
        self.store = store
        self.art = art
        self.actions = actions
        _arranging = State(initialValue: arranging)
    }

    /// What the stage calls as a part is dragged. The layout is saved when the drag ends.
    private var editor: StageEditor? {
        guard arranging else { return nil }
        return StageEditor { part, delta, ended in
            let base = dragBase ?? store.prefs.fullScreenLayout
            if dragBase == nil { dragBase = base }
            let next = base.moved(part, dx: Double(delta.width), dy: Double(delta.height))
            if ended {
                store.prefs.fullScreenLayout = next
                dragBase = nil
                draft = nil
            } else {
                draft = next
            }
        }
    }

    var body: some View {
        let interval = store.prefs.fullScreenLively ? 1.0 / 60.0 : 1.0 / 30.0
        return ZStack(alignment: .top) {
            TimelineView(.animation(minimumInterval: interval)) { timeline in
                GeometryReader { geo in
                    FullScreenStage(scene: makeScene(at: timeline.date), size: geo.size, edit: editor)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.updatesFrequently)

            if controlsVisible || arranging {
                FullScreenControls(store: store, actions: actions, arranging: $arranging)
                    .padding(.top, 30)
                    .transition(.opacity)
            }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .onAppear { SoundBars.shared.begin(mode: store.prefs.soundBars) }
        .onDisappear { SoundBars.shared.end() }
        .onChange(of: store.prefs.soundBars) { SoundBars.shared.modeChanged($0) }
        .onContinuousHover { phase in
            if case .active = phase {
                lastMove = Date()
                if !controlsVisible {
                    withAnimation(.lbOut(0.25)) { controlsVisible = true }
                }
            }
        }
        .task {
            // Fade the controls and hide the pointer after three quiet seconds.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                let idle = Date().timeIntervalSince(lastMove) > 3 && !arranging
                if idle == controlsVisible {
                    withAnimation(.lbOut(0.3)) { controlsVisible = !idle }
                    if idle { NSCursor.setHiddenUntilMouseMoves(true) }
                }
            }
        }
    }

    /// What VoiceOver reads: the song and the line being sung.
    private var accessibilityText: String {
        var parts: [String] = []
        if let snap = controller.snapshot {
            parts.append(snap.artist.isEmpty ? snap.title : "\(snap.title), \(snap.artist)")
        }
        if let line = controller.currentText ?? controller.placeholder {
            parts.append(line)
        }
        return parts.isEmpty ? tr("Full-Screen Lyrics") : parts.joined(separator: ". ")
    }

    private func makeScene(at date: Date) -> FullScreenScene {
        let p = store.prefs
        let uptime = ProcessInfo.processInfo.systemUptime
        var scene = FullScreenScene()
        scene.apply(p)
        scene.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        scene.lines = controller.lines
        scene.translations = controller.translations
        scene.palette = art.palette.current(at: uptime)
        scene.artwork = art.sharp
        scene.blurred = art.blurred
        scene.time = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 86_400)
        scene.now = date
        if let draft { scene.layout = draft }
        scene.bars = SoundBars.shared.levels(time: scene.time, playing: controller.snapshot?.isPlaying ?? false, uptime: uptime)

        if let snap = controller.snapshot {
            scene.title = snap.title
            scene.artist = snap.artist
            let raw = snap.position(at: uptime)
            let position = raw - controller.effectiveOffset(for: snap.trackID)
            scene.duration = snap.duration
            scene.elapsed = snap.duration > 0 ? min(max(raw, 0), snap.duration) : max(raw, 0)
            if snap.duration > 0 { scene.progress = min(max(raw / snap.duration, 0), 1) }
            var index: Int?
            if let current = controller.currentIndex, scene.lines.indices.contains(current) {
                index = current
                scene.activeIndex = current
                scene.fraction = LineProgress.fraction(index: current, in: scene.lines, at: position)
                scene.sinceLineStart = max(0, position - scene.lines[current].time)
            }
            // A long wait with nothing sung: the dots open between the lines.
            if scene.showBreaks, let gap = LineProgress.currentBreak(index: index, in: scene.lines, at: position) {
                scene.breakElapsed = position - gap.start
                scene.breakLength = gap.length
                let open = scene.breakGrow
                scene.center = index.map { Double($0) + 0.5 * open } ?? (-0.5 * open)
            }
        }
        scene.placeholder = scene.lines.isEmpty ? controller.placeholder : nil
        return scene
    }
}

// MARK: - Controls

/// The row of buttons that shows while the pointer moves.
struct FullScreenControls: View {
    @ObservedObject var store: PreferencesStore
    let actions: FullScreenActions
    @Binding var arranging: Bool

    var body: some View {
        VStack(spacing: 10) {
            if arranging {
                arrangeBar
            } else {
                mainBar
            }
        }
    }

    /// While arranging: a short line of help, and the two things to do.
    private var arrangeBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Text(tr("Drag a part where you want it"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(Color.white)
                    .padding(.horizontal, 12)
                Button(tr("Reset")) { store.prefs.fullScreenLayout = StageLayout() }
                    .buttonStyle(PressScaleStyle())
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color.white.opacity(store.prefs.fullScreenLayout.isDefault ? 0.4 : 1))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .disabled(store.prefs.fullScreenLayout.isDefault)
                Button(tr("Done")) { withAnimation(.lbOut(0.2)) { arranging = false } }
                    .buttonStyle(PressScaleStyle())
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color.black)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(Capsule().fill(Color.white))
            }
            .padding(5)
            .background(Capsule().fill(Color.black.opacity(0.62)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        }
    }

    private var mainBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(FullScreenStyle.allCases) { style in
                    let selected = store.prefs.fullScreenStyle == style
                    Button {
                        store.prefs.fullScreenStyle = style
                    } label: {
                        Image(systemName: style.symbol)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(selected ? Color.black : Color.white)
                            .frame(width: 36, height: 30)
                            .background(Capsule().fill(selected ? Color.white : Color.clear))
                    }
                    .buttonStyle(PressScaleStyle())
                    .help(style.title)
                    .accessibilityLabel(style.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }

                Rectangle().fill(Color.white.opacity(0.2)).frame(width: 1, height: 18).padding(.horizontal, 4)

                Button {
                    store.prefs.fullScreenLively.toggle()
                } label: {
                    Text(store.prefs.fullScreenLively ? tr("Lively") : tr("Calm"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                }
                .buttonStyle(PressScaleStyle())
                .help(tr("Switch how much the background moves"))

                Button {
                    withAnimation(.lbOut(0.2)) { arranging = true }
                } label: {
                    Image(systemName: "rectangle.3.group")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Color.white)
                        .frame(width: 36, height: 30)
                }
                .buttonStyle(PressScaleStyle())
                .help(tr("Arrange the parts"))
                .accessibilityLabel(tr("Arrange the parts"))

                Menu {
                    ForEach(NSScreen.screens.map(\.localizedName), id: \.self) { name in
                        Button(name) { actions.moveTo(name) }
                    }
                } label: {
                    Image(systemName: "display")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Color.white)
                        .frame(width: 36, height: 30)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(tr("Show on another display"))
                .accessibilityLabel(tr("Show on another display"))

                Button {
                    actions.close()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color.white)
                        .frame(width: 36, height: 30)
                }
                .buttonStyle(PressScaleStyle())
                .help(tr("Close"))
                .accessibilityLabel(tr("Close"))
            }
            .padding(5)
            .background(Capsule().fill(Color.black.opacity(0.62)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))

            Text(tr("Esc closes. ← → change the look. M switches motion."))
                .font(.system(size: 12))
                .foregroundColor(Color.white.opacity(0.55))
                .shadow(color: Color.black.opacity(0.6), radius: 3)
        }
    }
}
