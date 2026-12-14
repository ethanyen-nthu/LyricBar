// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import CryptoKit
import Foundation

/// Sharing a corrected copy of a song's lyrics with LRCLIB. Publishing there needs a small
/// proof of work first (the server hands out a challenge and checks the answer), then one
/// POST. Nothing here runs unless the person asks for it.
public enum LRCLIBPublish {
    public struct Challenge: Decodable, Equatable, Sendable {
        public let prefix: String
        public let target: String
    }

    /// What gets sent to LRCLIB.
    public struct Payload: Encodable, Equatable, Sendable {
        public let trackName: String
        public let artistName: String
        public let albumName: String
        public let duration: Int
        public let plainLyrics: String
        public let syncedLyrics: String
    }

    public enum Result: Equatable, Sendable {
        case created
        case rejected(status: Int)
        case tooManyRequests
    }

    // MARK: The lyrics to send

    /// The song's lines as LRC text, each moved by `shift` seconds (positive = later).
    public static func syncedText(lines: [LyricLine], shift: Double) -> String {
        lines.map { line in
            let t = max(0, line.time + shift)
            let hundredths = Int((t * 100).rounded())
            let minutes = hundredths / 6000
            let seconds = (hundredths / 100) % 60
            return String(format: "[%02d:%02d.%02d] %@", minutes, seconds, hundredths % 100, line.text)
        }.joined(separator: "\n")
    }

    /// The payload for a song from LRCLIB with its timing corrected by `shift`. Nil when the
    /// record doesn't say enough to identify the song, or there are no timed lines.
    public static func payload(record: LRCLIBRecord, lines: [LyricLine], shift: Double) -> Payload? {
        guard record.id > 0,
              let title = record.trackName, !title.isEmpty,
              let artist = record.artistName, !artist.isEmpty,
              let duration = record.duration, duration > 0,
              !lines.isEmpty, shift.isFinite, abs(shift) >= 0.2, abs(shift) <= 20
        else { return nil }
        let plain = (record.plainLyrics ?? "").isEmpty ? lines.map(\.text).joined(separator: "\n") : (record.plainLyrics ?? "")
        return Payload(
            trackName: title,
            artistName: artist,
            albumName: record.albumName ?? "",
            duration: Int(duration.rounded()),
            plainLyrics: plain,
            syncedLyrics: syncedText(lines: lines, shift: shift)
        )
    }

    // MARK: Proof of work

    static func bytes(fromHex hex: String) -> [UInt8]? {
        let chars = Array(hex.utf8)
        guard chars.count % 2 == 0 else { return nil }
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 65...70: return c - 55
            case 97...102: return c - 87
            default: return nil
            }
        }
        var out: [UInt8] = []
        out.reserveCapacity(chars.count / 2)
        var i = 0
        while i < chars.count {
            guard let hi = nibble(chars[i]), let lo = nibble(chars[i + 1]) else { return nil }
            out.append(hi << 4 | lo)
            i += 2
        }
        return out
    }

    /// True when SHA-256 of the prefix followed by the nonce (as decimal text) is below the
    /// target, byte by byte from the front.
    static func isValid(prefix: String, nonce: UInt64, target: [UInt8]) -> Bool {
        var hasher = SHA256()
        hasher.update(data: Data(prefix.utf8))
        hasher.update(data: Data(String(nonce).utf8))
        return Array(hasher.finalize()).lexicographicallyPrecedes(target)
    }

    /// Looks for a nonce that satisfies the challenge, on every core, and returns it as
    /// text. Nil if the target is malformed, the search is cancelled, or `limit` tries
    /// each came up empty.
    public static func solve(prefix: String, targetHex: String, workers: Int = ProcessInfo.processInfo.activeProcessorCount, limit: UInt64 = 600_000_000) async -> String? {
        guard let target = bytes(fromHex: targetHex), !target.isEmpty else { return nil }
        let count = max(1, workers)
        let base: SHA256 = {
            var h = SHA256()
            h.update(data: Data(prefix.utf8))
            return h
        }()
        return await withTaskGroup(of: UInt64?.self) { group in
            for worker in 0..<count {
                group.addTask {
                    var nonce = UInt64(worker)
                    var sinceCheck = 0
                    while nonce < limit {
                        var hasher = base
                        hasher.update(data: Data(String(nonce).utf8))
                        if Array(hasher.finalize()).lexicographicallyPrecedes(target) { return nonce }
                        nonce += UInt64(count)
                        sinceCheck += 1
                        if sinceCheck == 2048 {
                            sinceCheck = 0
                            if Task.isCancelled { return nil }
                        }
                    }
                    return nil
                }
            }
            for await found in group {
                if let found {
                    group.cancelAll()
                    return String(found)
                }
            }
            return nil
        }
    }
}

extension LRCLIBClient {
    /// Asks LRCLIB for a challenge, solves it and publishes `payload`. Throws when the
    /// network fails, the challenge can't be solved, or the replies don't make sense.
    public func publish(_ payload: LRCLIBPublish.Payload) async throws -> LRCLIBPublish.Result {
        var challengeRequest = URLRequest(url: Self.baseURL.appendingPathComponent("request-challenge"))
        challengeRequest.httpMethod = "POST"
        challengeRequest.timeoutInterval = 15
        challengeRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (challengeData, challengeResponse) = try await URLSession.shared.data(for: challengeRequest)
        guard let challengeHTTP = challengeResponse as? HTTPURLResponse, challengeHTTP.statusCode == 200 else {
            throw LyricsError.invalidResponse
        }
        let challenge = try JSONDecoder().decode(LRCLIBPublish.Challenge.self, from: challengeData)
        guard let nonce = await LRCLIBPublish.solve(prefix: challenge.prefix, targetHex: challenge.target) else {
            throw LyricsError.invalidResponse
        }

        var request = URLRequest(url: Self.baseURL.appendingPathComponent("publish"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("\(challenge.prefix):\(nonce)", forHTTPHeaderField: "X-Publish-Token")
        request.httpBody = try JSONEncoder().encode(payload)
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LyricsError.invalidResponse }
        switch http.statusCode {
        case 200, 201: return .created
        case 429: return .tooManyRequests
        default: return .rejected(status: http.statusCode)
        }
    }
}
