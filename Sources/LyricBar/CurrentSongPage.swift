// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

/// What the Current Song page shows of where the lyrics came from.
struct LyricsOrigin: Equatable {
    /// "LRCLIB #123", "Kugou", "NetEase", "your lyrics folder", or empty when nothing says.
    var source: String
    var timing: Timing
    var lineCount: Int
    var trace: [String]

    enum Timing: Equatable {
        case words, lines, approximate, none
    }
}

extension LyricsController {
    var lyricsOrigin: LyricsOrigin {
        let timing: LyricsOrigin.Timing
        if lines.isEmpty { timing = .none }
        else if status == .estimated { timing = .approximate }
        else if lines.contains(where: { !$0.words.isEmpty }) { timing = .words }
        else { timing = .lines }
        var source = ""
        if demoMode { source = "Sample lyrics" }
        else if let record = currentRecord { source = LyricSourceName.name(forRecordID: record.id) }
        return LyricsOrigin(source: source, timing: timing, lineCount: lines.count, trace: lookupTrace)
    }
}

/// The song that is playing, where its lyrics came from, and every line of them.
struct CurrentSongPage: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController
    var findAnother: () -> Void
    var importFile: () -> Void = {}
    var syncLyrics: () -> Void = {}
    @State private var copied = false

    var body: some View {
        SettingsPage(tr("Current song"), tr("What is playing, where its lyrics came from, and every line of them.")) {
            if let snap = controller.snapshot {
                VStack(alignment: .leading, spacing: 12) {
                    SongHero(controller: controller, snap: snap)
                    TimingNote(controller: controller)
                }
                if let seconds = controller.introSuggestion, !controller.resyncPicking {
                    IntroBanner(controller: controller, seconds: seconds)
                } else if let guess = controller.approximateTiming, !controller.resyncPicking {
                    ApproximateTimingBanner(controller: controller, moved: guess.moved, speed: guess.speed)
                }
                if controller.resyncPicking {
                    ResyncBanner(controller: controller)
                }
                LyricsFlow(controller: controller)
                HStack(spacing: 10) {
                    Button(controller.resyncPicking ? tr("Cancel resync") : tr("Resync")) {
                        if controller.resyncPicking { controller.cancelResync() } else { controller.beginResync() }
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(!controller.canResync && !controller.resyncPicking)
                    .help(tr("Lines the lyrics up with what you hear: click the line that is being sung."))
                    if #available(macOS 14.2, *) {
                        Button(controller.isListeningNow ? tr("Stop listening") : tr("Check by listening")) {
                            if controller.isListeningNow { controller.cancelListening() } else { controller.listenNow() }
                        }
                        .buttonStyle(PillButtonStyle())
                        .disabled(controller.status != .synced)
                        .help(tr("Listens to the music, turns the singing into words on this Mac, and moves the lyrics to when they are really sung. Nothing is recorded or sent anywhere."))
                    }
                    Button(tr("Reload lyrics")) { controller.reloadLyrics() }
                        .buttonStyle(PillButtonStyle())
                    Button(tr("Find another version…"), action: findAnother)
                        .buttonStyle(PillButtonStyle())
                    Button(copied ? tr("Copied") : tr("Copy lyrics")) {
                        let text = controller.lines.map(\.text).joined(separator: "\n")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        copied = true
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(controller.lines.isEmpty)
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 0) {
                CollapsibleSection(tr("Fix this song's lyrics"), detail: tr("Your own file, your own timing, and sharing a fix")) {
                    if controller.currentTrackOffset != 0 {
                        Row(tr("This song"), detail: tr("Moved by hand")) {
                            HStack(spacing: 12) {
                                Text(String(format: "%+.1f s", controller.currentTrackOffset))
                                    .font(.system(size: 12.5))
                                    .monospacedDigit()
                                    .foregroundStyle(UI.textSecondary)
                                Button(tr("Reset")) { controller.resetTrackOffset() }
                                    .buttonStyle(PillButtonStyle())
                            }
                        }
                    }
                    Row(tr("Have a lyrics file?"), detail: tr("Use a .lrc or .txt file for this song.")) {
                        Button(tr("Import…"), action: importFile)
                            .buttonStyle(PillButtonStyle())
                            .disabled(controller.demoMode)
                    }
                    Row(tr("Time them yourself"), detail: tr("Play the song and press Space as each line starts. For songs whose lyrics have no timing, or the wrong one.")) {
                        Button(tr("Start…"), action: syncLyrics)
                            .buttonStyle(PillButtonStyle())
                            .disabled(controller.demoMode)
                    }
                    Row(
                        tr("Share a timing fix"),
                        detail: tr("After you correct a song's timing here, upload the fix to LRCLIB so it is right for everyone. Nothing is sent unless you confirm.")
                    ) {
                        Button(tr("Share…")) { controller.shareTimingFix() }
                            .buttonStyle(PillButtonStyle())
                            .disabled(controller.timingFix == nil)
                    }
                }
                SourcesList(store: store, controller: controller)
                if !controller.lyricsOrigin.trace.isEmpty {
                    CollapsibleSection(tr("How these lyrics were found")) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(controller.lyricsOrigin.trace.prefix(14).enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(UI.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.vertical, 12)
                        .background(UI.row)
                    }
                }
                }
            } else {
                EmptySong(controller: controller)
            }
        }
        // The cover is only fetched when something shows it; this page does.
        .onAppear { controller.setSongPageWantsArtwork(true) }
        .onDisappear { controller.setSongPageWantsArtwork(false) }
    }
}

/// Says what the next click on a line will do, while "Resync" is waiting for it.
/// A video that runs well past its lyrics: a note and a one-tap shift, never applied by itself.
private struct IntroBanner: View {
    @ObservedObject var controller: LyricsController
    let seconds: Int

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock")
                .font(.system(size: 14, weight: .semibold))
                .accentForeground()
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("This video may start with an intro"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(UI.textPrimary)
                Text(String(format: tr("The lyrics end %ld s before this video does. If it begins with an intro, they show that much too early."), seconds))
                    .font(.system(size: 11.5))
                    .foregroundStyle(UI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(String(format: tr("Start %ld s later"), seconds)) { controller.applyIntroSuggestion() }
                .buttonStyle(PillButtonStyle(kind: .primary))
            Button(tr("Not now")) { controller.dismissIntroSuggestion() }
                .buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(UI.surface))
        .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.accent.opacity(0.5), lineWidth: 1))
        .transition(.opacity)
    }
}

/// A video whose lyrics are the studio recording's: the timing is a guess, and Resync is the way to fix it.
private struct ApproximateTimingBanner: View {
    @ObservedObject var controller: LyricsController
    let moved: Int
    /// Not 0 when the lyrics' times were multiplied because the title says the speed was changed.
    var speed: Double = 0

    private var listenAvailable: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    /// What the banner says under its heading: what listening is doing or why it did not settle it, else why this is a guess.
    private var detail: String {
        if controller.isListeningNow {
            return tr("Listening to the song to find where the words are really sung. It takes a minute or two, and the song has to keep playing.")
        }
        if let why = controller.listenFailure { return String(format: tr("Listening did not settle it: %@"), why) }
        if speed > 0 {
            return tr("This looks sped up or slowed down, so LyricBar stretched the studio recording's lyrics to fit its length. If they are off, tap Resync.")
        }
        if moved > 0 {
            return String(format: tr("These lyrics are timed to the studio recording. This video is longer, so LyricBar started them %ld s later as a guess. If they are off, tap Resync."), moved)
        }
        return tr("These lyrics are timed to the studio recording, and this video may not follow it exactly. If they are off, tap Resync.")
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 14, weight: .semibold))
                .accentForeground()
            VStack(alignment: .leading, spacing: 2) {
                Text(speed > 0 ? tr("The timing is a guess for this version") : tr("The timing is a guess for this video"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(UI.textPrimary)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(UI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if #available(macOS 14.2, *) {
                if controller.isListeningNow {
                    Button(tr("Stop listening")) { controller.cancelListening() }
                        .buttonStyle(PillButtonStyle())
                } else {
                    Button(tr("Check by listening")) { controller.listenNow() }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                        .help(tr("Listens to the music, turns the singing into words on this Mac, and moves the lyrics to when they are really sung. Nothing is recorded or sent anywhere."))
                }
            }
            Button(tr("Resync")) { controller.beginResync() }
                .buttonStyle(PillButtonStyle(kind: listenAvailable ? .secondary : .primary))
            Button(tr("Not now")) { controller.dismissApproximateTiming() }
                .buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(UI.surface))
        .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.accent.opacity(0.5), lineWidth: 1))
        .transition(.opacity)
    }
}

private struct ResyncBanner: View {
    @ObservedObject var controller: LyricsController

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "scope")
                .font(.system(size: 14, weight: .semibold))
                .accentForeground()
            VStack(alignment: .leading, spacing: 2) {
                Text(controller.resyncIsSecondClick ? tr("Now click the line you hear right now, further into the song") : tr("Click the line you hear right now"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(UI.textPrimary)
                Text(controller.resyncIsSecondClick
                     ? tr("Two clicks, early and late, tell LyricBar how much the lyrics drift, and it stretches this song's timing to match.")
                     : tr("Click it just as it starts. LyricBar moves this song's timing to match, and you can fine-tune it with the buttons in the menu bar panel."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(UI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(tr("Cancel")) { controller.cancelResync() }
                .buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(UI.surface))
        .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.accent.opacity(0.5), lineWidth: 1))
        .transition(.opacity)
    }
}

private struct EmptySong: View {
    @ObservedObject var controller: LyricsController

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(UI.textTertiary)
                .accessibilityHidden(true)
            Text(tr("Nothing playing"))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(UI.textPrimary)
            Text(String(format: tr("Press play in %@ and the song shows up here."), controller.playerName))
                .font(.system(size: 12.5))
                .foregroundStyle(UI.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 70)
    }
}

private func clock(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds.rounded()))
    return String(format: "%d:%02d", total / 60, total % 60)
}

private struct SongHero: View {
    @ObservedObject var controller: LyricsController
    let snap: PlaybackSnapshot

    /// The song, set plainly: a square cover, the title in a serif, and the facts under it, between two rules.
    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            cover
                .frame(width: 128, height: 128)
                .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous).strokeBorder(UI.ink.opacity(0.16), lineWidth: 1))
            VStack(alignment: .leading, spacing: 4) {
                Text(snap.title)
                    .font(UI.title(26))
                    .tracking(-0.3)
                    .foregroundStyle(UI.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !snap.artist.isEmpty {
                    Text(snap.artist)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(UI.textSecondary)
                        .lineLimit(1)
                }
                if !snap.album.isEmpty {
                    Text(snap.album)
                        .font(.system(size: 12.5))
                        .foregroundStyle(UI.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 10)
                SongProgress(snap: snap)
                OriginChips(controller: controller)
                    .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 128)
        }
        .padding(.vertical, 20)
        .overlay(alignment: .top) { UI.rule.frame(height: 1) }
        .overlay(alignment: .bottom) { UI.line.frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var cover: some View {
        if let image = controller.artwork {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                LinearGradient(colors: [UI.ink.opacity(0.10), UI.ink.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(UI.textTertiary)
            }
        }
    }
}

/// How far into the song it is: a slim bar and the times either side.
private struct SongProgress: View {
    let snap: PlaybackSnapshot

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let position = snap.position(at: ProcessInfo.processInfo.systemUptime)
            let fraction = snap.duration > 0 ? min(max(position / snap.duration, 0), 1) : 0
            VStack(spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(UI.ink.opacity(0.18))
                        Rectangle().fill(UI.accent).frame(width: max(2, geo.size.width * fraction))
                    }
                }
                .frame(height: 2)
                HStack(spacing: 6) {
                    Image(systemName: snap.isPlaying ? "play.fill" : "pause.fill")
                        .font(.system(size: 8.5))
                        .accessibilityHidden(true)
                    Text(clock(position))
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    if snap.duration > 0 { Text(clock(snap.duration)).monospacedDigit() }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(UI.textSecondary)
            }
        }
    }
}

/// Three small facts about the lyrics: where they came from, how they are timed, how long they are.
private struct OriginChips: View {
    @ObservedObject var controller: LyricsController

    var body: some View {
        let origin = controller.lyricsOrigin
        WrapLayout(spacing: 6) {
            chip(symbol: "text.quote", text: origin.source.isEmpty ? controller.statusText : origin.source)
            if origin.timing != .none {
                chip(symbol: "waveform", text: timingText(origin.timing))
                chip(symbol: "list.number", text: String(format: tr("%ld lines"), origin.lineCount))
            }
        }
    }

    private func timingText(_ timing: LyricsOrigin.Timing) -> String {
        switch timing {
        case .words: return tr("Timed per word")
        case .lines: return tr("Timed per line")
        case .approximate: return tr("Approximate timing")
        case .none: return ""
        }
    }

    private func chip(symbol: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10.5))
                .accessibilityHidden(true)
            Text(text)
                .lineLimit(1)
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(UI.textPrimary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.ink.opacity(0.22), lineWidth: 1))
    }
}

/// What the timing chip does not say: it is the source's timing for its own copy of the song.
private struct TimingNote: View {
    @ObservedObject var controller: LyricsController

    var body: some View {
        let timing = controller.lyricsOrigin.timing
        if timing == .lines || timing == .words {
            Text(note)
                .font(.system(size: 11.5))
                .foregroundStyle(UI.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var note: String {
        var note = tr("Timing comes from the lyrics source, so it can differ from your copy of the song. Out of sync? Resync once to fix a shift, twice (early and late in the song) to fix drift.")
        if let theirs = controller.currentRecord?.duration, let ours = controller.snapshot?.duration,
           theirs > 0, ours > 0, abs(theirs - ours) >= 1.5 {
            note = String(format: tr("These lyrics were timed for a %@ copy; yours is %@."), PlaybackClock.text(theirs), PlaybackClock.text(ours)) + " " + note
        }
        return note
    }
}

/// Every place LyricBar looks for lyrics, with the one these came from marked.
private struct SourcesList: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController

    private struct Item: Identifiable {
        var id: String
        var title: String
        var detail: String
        var on: Bool
        var used: Bool
    }

    private var items: [Item] {
        let used = controller.lyricsOrigin.source
        let prefs = store.prefs
        return [
            Item(id: "folder", title: tr("Your lyrics folder"), detail: tr("Your own .lrc files, used before anything online"),
                 on: !prefs.lyricsFolder.isEmpty, used: used == "your lyrics folder"),
            Item(id: "lrclib", title: "LRCLIB", detail: tr("A community database of timed lyrics"),
                 on: true, used: used.hasPrefix("LRCLIB")),
            Item(id: "amll", title: "AMLL TTML DB", detail: tr("Lyrics timed word by word by hand, from a free public-domain library"),
                 on: prefs.useAMLL, used: used == "AMLL TTML DB"),
            Item(id: "kugou", title: "Kugou", detail: tr("Times every word, mostly for Chinese, Japanese, Korean and English songs"),
                 on: prefs.useKugou, used: used == "Kugou"),
            Item(id: "better", title: "Better Lyrics", detail: tr("Apple Music's word-by-word lyrics, from a free community service"),
                 on: prefs.useBetterLyrics, used: used == "Better Lyrics"),
            Item(id: "netease", title: "NetEase", detail: tr("A large Chinese catalogue, used when the others have nothing"),
                 on: prefs.useNetEase, used: used == "NetEase"),
            Item(id: "description", title: tr("The video's description"), detail: tr("Many labels write the lyrics under their music videos on YouTube"),
                 on: prefs.youTubeEnabled, used: used == "the video's description"),
            Item(id: "vocadb", title: "VocaDB", detail: tr("A community database of Vocaloid songs, text only"),
                 on: prefs.useVocaDB, used: used == "VocaDB"),
        ]
    }

    var body: some View {
        CollapsibleSection(tr("Where LyricBar looks")) {
            ForEach(items) { item in
                Row(item.title, detail: item.detail) {
                    if item.used {
                        Label(tr("Used for this song"), systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(UI.ok)
                    } else {
                        Text(item.on ? tr("On") : tr("Off"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(UI.textTertiary)
                    }
                }
            }
        }
    }
}

/// All the lyrics, set large straight on the page rather than in a box: the line being sung is lit
/// and kept in the middle, the rest fall away above and below it.
private struct LyricsFlow: View {
    @ObservedObject var controller: LyricsController

    var body: some View {
        let lines = controller.lines
        if lines.isEmpty {
            Text(controller.statusText)
                .font(.system(size: 13))
                .foregroundStyle(UI.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 140)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        Color.clear.frame(height: 150)
                        ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                            let distance = controller.currentIndex.map { abs($0 - index) } ?? 3
                            let current = distance == 0
                            FlowLine(
                                text: line.text.isEmpty ? "\u{266A}" : line.text,
                                current: current,
                                distance: distance,
                                canJump: controller.canResync,
                                resyncing: controller.resyncPicking
                            ) { controller.seekToLine(index) }
                                .id(index)
                        }
                        Color.clear.frame(height: 190)
                    }
                    .padding(.horizontal, 6)
                }
                .scrollIndicators(.hidden)
                .frame(height: 540)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.16),
                            .init(color: .black, location: 0.84),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .onAppear {
                    if let index = controller.currentIndex { proxy.scrollTo(index, anchor: .center) }
                }
                .onChange(of: controller.currentIndex) { index in
                    guard let index else { return }
                    withAnimation(.lbOut(0.45)) { proxy.scrollTo(index, anchor: .center) }
                }
            }
        }
    }
}

/// One lyric line of the Current song page. A click jumps the song there (or, after "Resync",
/// says this is the line being sung), whichever player the song is in.
private struct FlowLine: View {
    let text: String
    let current: Bool
    let distance: Int
    let canJump: Bool
    let resyncing: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 25, weight: .semibold))
                .tracking(-0.3)
                .lineSpacing(2)
                .foregroundStyle(UI.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(current || (hovering && canJump) ? 1 : max(0.22, 0.5 - Double(distance - 1) * 0.1))
                .scaleEffect(current || (hovering && canJump) ? 1 : 0.93, anchor: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canJump)
        .onHover { hovering = $0 }
        .animation(.lbOut(0.25), value: current)
        .animation(.lbOut(0.15), value: hovering)
        .help(canJump ? (resyncing ? tr("This is the line being sung") : tr("Jump the song to this line")) : "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityHint(canJump ? (resyncing ? tr("Lines the lyrics up with the song") : tr("Jumps the song to this line")) : "")
        .accessibilityAddTraits(canJump ? .isButton : [])
    }
}
