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
                OriginChips(controller: controller)
                SourcesList(store: store, controller: controller)
                if !controller.lyricsOrigin.trace.isEmpty {
                    SettingsSection(tr("How these lyrics were found")) {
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
                SettingsSection(tr("Lyrics")) {
                    FullLyricsList(controller: controller)
                }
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
            } else {
                EmptySong(controller: controller)
            }
        }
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
        HStack(alignment: .center, spacing: 20) {
            cover
                .frame(width: 116, height: 116)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(UI.line, lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
            VStack(alignment: .leading, spacing: 5) {
                Text(snap.title)
                    .font(.system(size: 21, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(UI.textPrimary)
                    .lineLimit(2)
                if !snap.artist.isEmpty {
                    Text(snap.artist)
                        .font(.system(size: 14))
                        .foregroundStyle(UI.textSecondary)
                        .lineLimit(1)
                }
                if !snap.album.isEmpty {
                    Text(snap.album)
                        .font(.system(size: 12.5))
                        .foregroundStyle(UI.textTertiary)
                        .lineLimit(1)
                }
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let position = snap.position(at: ProcessInfo.processInfo.systemUptime)
                    HStack(spacing: 6) {
                        Image(systemName: snap.isPlaying ? "play.fill" : "pause.fill")
                            .font(.system(size: 9))
                            .accessibilityHidden(true)
                        Text(snap.duration > 0 ? "\(clock(position)) / \(clock(snap.duration))" : clock(position))
                            .monospacedDigit()
                        Text(snap.isPlaying ? tr("Playing") : tr("Paused"))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(UI.textSecondary)
                    .padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var cover: some View {
        if let image = controller.artwork {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                UI.surface
                Image(systemName: "music.note")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(UI.textTertiary)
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
        .background(Capsule(style: .continuous).fill(UI.surface))
        .overlay(Capsule(style: .continuous).strokeBorder(UI.line, lineWidth: 1))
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
        SettingsSection(tr("Where LyricBar looks")) {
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

/// All the lyrics in a scrolling card; the line being sung is lit and kept in view.
private struct FullLyricsList: View {
    @ObservedObject var controller: LyricsController

    var body: some View {
        let lines = controller.lines
        Group {
            if lines.isEmpty {
                Text(controller.statusText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(UI.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(UI.surface)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                                let current = controller.currentIndex == index
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(clock(line.time))
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(UI.textTertiary)
                                        .frame(width: 34, alignment: .trailing)
                                    Text(line.text.isEmpty ? "♪" : line.text)
                                        .font(.system(size: 13, weight: current ? .semibold : .regular))
                                        .foregroundStyle(current ? UI.textPrimary : UI.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(current ? Color.accentColor.opacity(0.16) : .clear)
                                )
                                .id(index)
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .padding(8)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: 340)
                    .background(UI.surface)
                    .onChange(of: controller.currentIndex) { index in
                        guard let index else { return }
                        withAnimation(.lbOut(0.3)) { proxy.scrollTo(index, anchor: .center) }
                    }
                }
            }
        }
    }
}
