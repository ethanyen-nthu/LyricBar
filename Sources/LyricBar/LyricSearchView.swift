// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import LyricBarCore
import SwiftUI

/// Manual lyric lookup, for songs where the automatic match is wrong or missing.
struct LyricSearchView: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject private var store = PreferencesStore.shared
    var onClose: () -> Void

    @State private var title = ""
    @State private var artist = ""
    @State private var results: [LRCLIBRecord] = []
    @State private var searching = false
    @State private var message: String?
    @State private var hovered: Int?
    @FocusState private var focusedField: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Find lyrics"))
                    .font(.system(size: 22, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(UI.textPrimary)
                Text(tr("Pick a result to use it for this song. Your choice is remembered."))
                    .font(.system(size: 12.5))
                    .foregroundStyle(UI.textSecondary)
            }

            HStack(spacing: 8) {
                field(tr("Title"), text: $title)
                field(tr("Artist"), text: $artist)
                Button(tr("Search")) { search() }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(searching || (title.isEmpty && artist.isEmpty))
            }
            .padding(.top, 18)

            ZStack {
                if results.isEmpty {
                    VStack(spacing: 8) {
                        if searching {
                            ProgressView().controlSize(.small)
                        }
                        Text(message ?? (searching ? tr("Searching…") : tr("Search by title and artist.")))
                            .font(.system(size: 12.5))
                            .foregroundStyle(UI.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(results) { record in
                                resultRow(record)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(results.isEmpty ? UI.surface : UI.line)
            .clipShape(RoundedRectangle(cornerRadius: UI.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.ink.opacity(0.06), lineWidth: 1))
            .padding(.top, 14)
        }
        .padding(.horizontal, 28)
        .padding(.top, 46)
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(UI.window)
        .appTheme(store.prefs)
        .ignoresSafeArea()
        .onAppear {
            if let snap = controller.snapshot {
                title = snap.title
                // "Jia Wei Li - Topic" is a channel's name, not the artist's.
                artist = YouTubeTitle.cleanChannel(snap.artist)
                search()
            }
        }
    }

    private func field(_ placeholder: String, text: Binding<String>) -> some View {
        let shape = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
        let focused = focusedField == placeholder
        return TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(UI.textPrimary)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(shape.fill(UI.surface))
            .overlay(shape.strokeBorder(focused ? UI.accent.opacity(0.75) : UI.ink.opacity(0.09), lineWidth: focused ? 1.5 : 1))
            .focused($focusedField, equals: placeholder)
            .animation(.lbOut(0.15), value: focused)
            .onSubmit { search() }
    }

    private func resultRow(_ record: LRCLIBRecord) -> some View {
        Button {
            controller.applyManual(record: record)
            onClose()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.trackName ?? tr("Untitled"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(UI.textPrimary)
                        .lineLimit(1)
                    Text([record.artistName, record.albumName].compactMap { $0 }.joined(separator: " — "))
                        .font(.system(size: 11.5))
                        .foregroundStyle(UI.textSecondary)
                        .lineLimit(1)
                    // The first words are what tells two versions of one song apart (a Mandarin
                    // and a Cantonese version are filed under nearly the same name and length).
                    let preview = Self.firstWords(of: record)
                    if !preview.isEmpty {
                        Text(preview)
                            .font(.system(size: 11.5))
                            .foregroundStyle(UI.textTertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if controller.currentRecord?.id == record.id {
                    Text(tr("In use"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(UI.accent)
                } else if let variety = LyricsVersions.variety(of: record) {
                    Text(variety == .cantonese ? tr("Cantonese") : tr("Mandarin"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(UI.textSecondary)
                }
                Text(record.hasSynced ? tr("Synced") : (record.instrumental == true ? tr("Instrumental") : tr("Text only")))
                    .font(.system(size: 11.5, weight: .medium))
                    .accentForeground(record.hasSynced, otherwise: UI.textTertiary)
                if let d = record.duration {
                    Text(Self.format(d))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(UI.textTertiary)
                        .frame(width: 36, alignment: .trailing)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovered == record.id ? UI.surfaceHover : UI.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = record.id } else if hovered == record.id { hovered = nil }
        }
    }

    private func search() {
        searching = true
        message = nil
        let provider = controller.provider
        let t = title
        let a = artist
        Task {
            do {
                var found = try await provider.client.search(title: t, artist: a, query: nil)
                // The same song is often filed under a slightly different name (a Mandarin and a
                // Cantonese version, "Song" and "Song Strangers"): look under those names too.
                var ids = Set(found.map(\.id))
                for name in LyricsVersions.searchNames(for: t).dropFirst().prefix(4) where !t.isEmpty {
                    guard let more = try? await provider.client.search(title: name, artist: nil, query: nil) else { continue }
                    for record in more where ids.insert(record.id).inserted { found.append(record) }
                }
                let inUse = controller.currentRecord?.id
                results = found.filter { $0.hasContent }.sorted { lhs, rhs in
                    (lhs.id == inUse ? 0 : 1) < (rhs.id == inUse ? 0 : 1)
                }
                message = results.isEmpty ? tr("No matches. Try a shorter title or drop the artist.") : nil
            } catch {
                results = []
                message = String(format: tr("Search failed: %@"), error.localizedDescription)
            }
            searching = false
        }
    }

    /// The first line sung (or written, for text without timing).
    private static func firstWords(of record: LRCLIBRecord) -> String {
        if record.hasSynced { return LyricsVersions.firstSungLine(record) }
        let first = (record.plainLyrics ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return first.trimmingCharacters(in: .whitespaces)
    }

    private static func format(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
