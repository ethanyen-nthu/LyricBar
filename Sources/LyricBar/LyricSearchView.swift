import LyricBarCore
import SwiftUI

/// Manual lyric lookup, for songs where the automatic match is wrong or missing.
struct LyricSearchView: View {
    @ObservedObject var controller: LyricsController
    var onClose: () -> Void

    @State private var title = ""
    @State private var artist = ""
    @State private var results: [LRCLIBRecord] = []
    @State private var searching = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Find lyrics").font(.headline)
            HStack {
                TextField("Title", text: $title)
                TextField("Artist", text: $artist)
                Button("Search") { search() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(searching || (title.isEmpty && artist.isEmpty))
            }

            if searching {
                ProgressView().controlSize(.small)
            } else if let message {
                Text(message).foregroundStyle(.secondary)
            }

            List(results) { record in
                Button {
                    controller.applyManual(record: record)
                    onClose()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.trackName ?? "Untitled").lineLimit(1)
                            Text([record.artistName, record.albumName].compactMap { $0 }.joined(separator: " — "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(record.hasSynced ? "Synced" : (record.instrumental == true ? "Instrumental" : "Text only"))
                            .font(.caption)
                            .foregroundStyle(record.hasSynced ? Color.accentColor : Color.secondary)
                        if let d = record.duration {
                            Text(Self.format(d)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: 220)

            Text("Pick a result to use it for this song. It's remembered in the lyrics cache.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 560, height: 420)
        .onAppear {
            if let snap = controller.snapshot {
                title = snap.title
                artist = snap.artist
                search()
            }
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
                let found = try await provider.client.search(title: t, artist: a)
                results = found.filter { $0.hasContent }
                message = results.isEmpty ? "No matches. Try a shorter title or drop the artist." : nil
            } catch {
                results = []
                message = "Search failed: \(error.localizedDescription)"
            }
            searching = false
        }
    }

    private static func format(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
