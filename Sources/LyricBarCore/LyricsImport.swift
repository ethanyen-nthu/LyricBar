import Foundation

/// Lyrics a person brings themselves, from a `.lrc` (timed) or `.txt` (plain) file.
public enum LyricsImport {
    /// The biggest file taken in. Real lyrics are a few kilobytes.
    public static let maxBytes = 1_000_000

    /// Turns the text of a lyrics file into a record for the song playing: timed when it has
    /// `[mm:ss.xx]` tags, plain text otherwise. Nil when the file holds no words.
    public static func record(
        fromFile text: String,
        title: String,
        artist: String,
        album: String,
        duration: Double
    ) -> LRCLIBRecord? {
        let cleaned = text
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        let timedLines = LRC.parse(cleaned)
        let hasWords = timedLines.contains { !$0.text.isEmpty }
        let timed = !timedLines.isEmpty && hasWords
        if !timed && !cleaned.contains(where: { !$0.isWhitespace && $0 != "[" && $0 != "]" }) { return nil }

        return LRCLIBRecord(
            id: -1,
            trackName: title,
            artistName: artist,
            albumName: album,
            duration: duration > 0 ? duration : nil,
            instrumental: false,
            plainLyrics: timed ? nil : cleaned,
            syncedLyrics: timed ? cleaned : nil
        )
    }
}
