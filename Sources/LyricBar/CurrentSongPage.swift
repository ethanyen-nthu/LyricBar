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
    @State private var copied = false

    var body: some View {
        SettingsPage(tr("Current song"), tr("What is playing, where its lyrics came from, and every line of them.")) {
            if let snap = controller.snapshot {
                SongHero(controller: controller, snap: snap)
                LyricsFlow(controller: controller)
                HStack(spacing: 10) {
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
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(UI.surface)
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

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        HStack(alignment: .center, spacing: 24) {
            cover
                .frame(width: 156, height: 156)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                .shadow(color: .black.opacity(0.38), radius: 22, y: 12)
            VStack(alignment: .leading, spacing: 4) {
                Text(snap.title)
                    .font(.system(size: 27, weight: .semibold))
                    .tracking(-0.5)
                    .foregroundStyle(UI.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !snap.artist.isEmpty {
                    Text(snap.artist)
                        .font(.system(size: 15.5, weight: .medium))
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
            .frame(height: 156)
        }
        .padding(22)
        .background { wash.clipShape(shape) }
        .overlay(shape.strokeBorder(UI.edge, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    /// The cover, blurred and washed out behind the card, so the card takes the song's colours.
    @ViewBuilder private var wash: some View {
        ZStack {
            UI.surface
            if let image = controller.artwork {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .scaleEffect(1.6)
                    .blur(radius: 46)
                    .saturation(1.25)
                    .opacity(0.5)
            } else {
                LinearGradient(colors: [UI.accent.opacity(0.20), UI.accent.opacity(0.02)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            // Keeps the text readable whatever the cover is, on a light window or a dark one.
            UI.windowSolid.opacity(0.46)
        }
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
                        Capsule().fill(UI.ink.opacity(0.14))
                        Capsule().fill(UI.accent).frame(width: max(4, geo.size.width * fraction))
                    }
                }
                .frame(height: 4)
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
        HStack(spacing: 8) {
            chip(symbol: "text.quote", text: origin.source.isEmpty ? controller.statusText : origin.source)
            if origin.timing != .none {
                chip(symbol: "waveform", text: timingText(origin.timing))
                chip(symbol: "list.number", text: String(format: tr("%ld lines"), origin.lineCount))
            }
            Spacer(minLength: 0)
        }
    }

    private func timingText(_ timing: LyricsOrigin.Timing) -> String {
        switch timing {
        case .words: return tr("Word by word")
        case .lines: return tr("Line by line")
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
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule(style: .continuous).fill(UI.ink.opacity(0.09)))
        .overlay(Capsule(style: .continuous).strokeBorder(UI.ink.opacity(0.10), lineWidth: 1))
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
            Item(id: "kugou", title: "Kugou", detail: tr("Times every word, mostly for Chinese, Japanese, Korean and English songs"),
                 on: prefs.useKugou, used: used == "Kugou"),
            Item(id: "better", title: "Better Lyrics", detail: tr("Apple Music's word-by-word lyrics, from a free community service"),
                 on: prefs.useBetterLyrics, used: used == "Better Lyrics"),
            Item(id: "netease", title: "NetEase", detail: tr("A large Chinese catalogue, used when the others have nothing"),
                 on: prefs.useNetEase, used: used == "NetEase"),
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
            Item(id: "kugou", title: "Kugou", detail: tr("Times every word, mostly for Chinese, Japanese, Korean and English songs"),
                 on: prefs.useKugou, used: used == "Kugou"),
            Item(id: "better", title: "Better Lyrics", detail: tr("Apple Music's word-by-word lyrics, from a free community service"),
                 on: prefs.useBetterLyrics, used: used == "Better Lyrics"),
            Item(id: "netease", title: "NetEase", detail: tr("A large Chinese catalogue, used when the others have nothing"),
                 on: prefs.useNetEase, used: used == "NetEase"),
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
                            Text(line.text.isEmpty ? "\u{266A}" : line.text)
                                .font(.system(size: 25, weight: .semibold))
                                .tracking(-0.3)
                                .lineSpacing(2)
                                .foregroundStyle(UI.textPrimary)
                                .opacity(current ? 1 : max(0.22, 0.5 - Double(distance - 1) * 0.1))
                                .scaleEffect(current ? 1 : 0.93, anchor: .leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .animation(.lbOut(0.35), value: current)
                                .id(index)
                                .accessibilityElement(children: .combine)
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
