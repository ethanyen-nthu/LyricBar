// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import LyricBarCore
import SwiftUI

/// Times a song's lyrics by hand, for songs whose lyrics have no timing (or the wrong one):
/// play the song and press Space as each line starts. The result is kept on this Mac, like a
/// lyrics file the person imported.
struct SyncEditorView: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject private var store = PreferencesStore.shared
    var onClose: () -> Void

    @State private var rows: [String] = []
    @State private var taps: [TimeInterval] = []
    @State private var trackID: String?
    @State private var songTitle = ""

    private var songChanged: Bool { controller.snapshot?.trackID != trackID }
    private var complete: Bool { !rows.isEmpty && taps.count == rows.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Time the lyrics yourself"))
                    .font(.system(size: 22, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(UI.textPrimary)
                Text(songTitle.isEmpty
                     ? tr("Play a song first.")
                     : String(format: tr("Play “%@”, then press Space the moment each line starts. Delete takes back the last tap."), songTitle))
                    .font(.system(size: 12.5))
                    .foregroundStyle(UI.textSecondary)
            }

            ZStack {
                if rows.isEmpty {
                    Text(tr("This song has no lyrics to time yet. Find lyrics or import a .txt file first."))
                        .font(.system(size: 12.5))
                        .foregroundStyle(UI.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(24)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                                    rowView(index, row).id(index)
                                }
                            }
                            .padding(8)
                        }
                        .scrollIndicators(.hidden)
                        .onChange(of: taps.count) { count in
                            withAnimation(.lbOut(0.25)) { proxy.scrollTo(min(count + 1, rows.count - 1), anchor: .center) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(UI.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(UI.ink.opacity(0.06), lineWidth: 1))
            .padding(.top, 14)

            if songChanged && trackID != nil {
                Text(tr("The song changed. Close this window and start again."))
                    .font(.system(size: 12))
                    .foregroundStyle(UI.textSecondary)
                    .padding(.top, 10)
            }

            HStack(spacing: 8) {
                Button(complete ? tr("All lines timed") : String(format: tr("Tap: line %d of %d"), min(taps.count + 1, max(rows.count, 1)), rows.count)) {
                    tap()
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .keyboardShortcut(.space, modifiers: [])
                .disabled(rows.isEmpty || complete || songChanged)

                Button(tr("Undo")) { if !taps.isEmpty { taps.removeLast() } }
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.delete, modifiers: [])
                    .disabled(taps.isEmpty)

                Button(tr("Start over")) { taps = [] }
                    .buttonStyle(PillButtonStyle())
                    .disabled(taps.isEmpty)

                Spacer()

                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    Text(positionText)
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(UI.textSecondary)
                }

                Button(tr("Cancel"), action: onClose)
                    .buttonStyle(PillButtonStyle())
                Button(tr("Save")) { save() }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .disabled(!complete || songChanged)
            }
            .padding(.top, 14)
        }
        .padding(.horizontal, 28)
        .padding(.top, 46)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(UI.window)
        .appTheme(store.prefs)
        .ignoresSafeArea()
        .onAppear(perform: load)
    }

    private func rowView(_ index: Int, _ row: String) -> some View {
        let done = index < taps.count
        let next = index == taps.count
        return HStack(spacing: 10) {
            Text(done ? Self.format(taps[index]) : "")
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(UI.textSecondary)
                .frame(width: 52, alignment: .trailing)
            Text(row)
                .font(.system(size: 14, weight: next ? .semibold : .regular))
                .foregroundStyle(done ? UI.textSecondary : UI.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(next ? UI.accent.opacity(0.18) : Color.clear))
        .accessibilityElement(children: .combine)
    }

    private var positionText: String {
        guard let snap = controller.snapshot else { return "" }
        return Self.format(snap.position(at: ProcessInfo.processInfo.systemUptime))
    }

    private static func format(_ seconds: TimeInterval) -> String {
        let tenths = Int((max(0, seconds) * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
    }

    private func load() {
        guard let snap = controller.snapshot, !controller.demoMode else { return }
        trackID = snap.trackID
        songTitle = snap.title
        // The song's own lines when they are timed; otherwise the plain words LRCLIB had.
        let text: String
        if controller.status == .synced, !controller.lines.isEmpty {
            text = controller.lines.map(\.text).joined(separator: "\n")
        } else {
            text = controller.currentRecord?.plainLyrics ?? controller.lines.map(\.text).joined(separator: "\n")
        }
        rows = TapSync.rows(from: text)
        taps = []
    }

    private func tap() {
        guard taps.count < rows.count, !songChanged, let snap = controller.snapshot else { return }
        taps.append(snap.position(at: ProcessInfo.processInfo.systemUptime))
    }

    private func save() {
        guard complete, !songChanged, let lrc = TapSync.lrc(rows: rows, taps: taps) else { return }
        if controller.applySelfTimed(lrcText: lrc) { onClose() }
    }
}
