// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Combine
import Foundation
import LyricBarCore
import Network

/// The large network for hearing words (`SpeechNet`), used for songs in Chinese, Japanese and Korean. It is many times the size of
/// the app, so the app fetches it by itself, once, when such a song plays, while nobody waits for it: until it is there the small networks do the work alone. Nothing has to be clicked.
///
/// It comes from LyricBar's own releases on GitHub, is compared with its known fingerprint before it is used, and is not
/// fetched over a phone's hotspot or in Low Data Mode.
@MainActor
final class SpeechModelStore: ObservableObject {
    static let shared = SpeechModelStore()

    enum State: Equatable {
        case missing, waiting, fetching(Double), ready, failed(String)
    }

    @Published private(set) var state: State = .missing

    /// A new network gets a new name, and the old one is thrown away.
    private nonisolated static let name = "speech-1.model"
    private static let size = 190_643_776
    private static let fingerprint = "05bfb298bd1ba8836e70a14157735b55fd92059177e93734cb3e1c0c9aa3f264"
    private static let source = URL(string: "https://github.com/ethanyen-nthu/LyricBar/releases/download/speech-1/speech-1.model")!

    /// Only Macs with an Apple chip are fast enough for it.
    nonisolated static var isForThisMac: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    nonisolated static var folder: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("LyricBar", isDirectory: true)
    }

    /// Where the network is, when it is there.
    nonisolated static var file: URL? {
        guard isForThisMac, let file = folder?.appendingPathComponent(name), FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }

    private var work: Task<Void, Never>?
    private var cancellable: AnyCancellable?

    private static let neededKey = "speechModelNeeded"
    private var isWanted = false
    /// Whether a song in Chinese, Japanese or Korean was ever listened to: the others do without.
    private var isNeeded = UserDefaults.standard.bool(forKey: SpeechModelStore.neededKey)

    /// Follows the setting: fetches the network when it is wanted, needed and missing, throws it away when it is not wanted.
    func follow(_ wanted: AnyPublisher<Bool, Never>) {
        guard Self.isForThisMac else { return }
        cancellable = wanted.removeDuplicates().sink { [weak self] on in
            guard let self else { return }
            self.isWanted = on
            if !on { self.discard() } else if self.isNeeded || Self.file != nil { self.start() }
        }
    }

    /// A song it is of use for is listened to.
    func need() {
        guard !isNeeded, isWanted else { return }
        isNeeded = true
        UserDefaults.standard.set(true, forKey: Self.neededKey)
        start()
    }

    private func start() {
        if Self.file != nil { state = .ready; return }
        guard work == nil else { return }
        state = .waiting
        work = Task { [weak self] in
            // The app has better things to do when it has just started.
            var pause: UInt64 = 20
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: pause * 1_000_000_000)
                guard !Task.isCancelled else { return }
                if await Self.isFreeToUse() {
                    do {
                        if let folder = Self.folder { try await self?.fetch(into: folder) }
                        self?.state = .ready
                        EventLog.shared.note("hearing words: the large network is here")
                        self?.work = nil
                        return
                    } catch {
                        guard !Task.isCancelled else { return }
                        self?.state = .failed(error.localizedDescription)
                        EventLog.shared.note("hearing words: the large network could not be fetched: \(error.localizedDescription)")
                    }
                } else {
                    self?.state = .waiting
                }
                pause = min(max(pause * 4, 300), 6 * 3600)
            }
        }
    }

    private func discard() {
        work?.cancel()
        work = nil
        state = .missing
        if let file = Self.folder?.appendingPathComponent(Self.name) { try? FileManager.default.removeItem(at: file) }
    }

    /// Whether this Mac is on a network that does not cost by the amount, or is asked to be careful with it.
    private nonisolated static func isFreeToUse() async -> Bool {
        let monitor = NWPathMonitor()
        defer { monitor.cancel() }
        return await withCheckedContinuation { continuation in
            let once = Once()
            monitor.pathUpdateHandler = { path in
                guard once.first() else { return }
                continuation.resume(returning: path.status == .satisfied && !path.isExpensive && !path.isConstrained)
            }
            monitor.start(queue: DispatchQueue(label: "app.lyricbar.speech-network"))
        }
    }

    private struct Problem: LocalizedError {
        var errorDescription: String?
    }

    /// The self-test fetches it into a folder of its own.
    @discardableResult
    func fetch(into folder: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? .max
        guard free > 2_000_000_000 else { throw Problem(errorDescription: "less than 2 GB are free on this Mac") }
        state = .fetching(0)
        var request = URLRequest(url: Self.source)
        request.allowsExpensiveNetworkAccess = false
        request.allowsConstrainedNetworkAccess = false
        let watcher = Watcher { [weak self] done in
            Task { @MainActor in if case .fetching = self?.state { self?.state = .fetching(done) } }
        }
        let (got, response) = try await URLSession.shared.download(for: request, delegate: watcher)
        defer { try? FileManager.default.removeItem(at: got) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem(errorDescription: "GitHub answered \((response as? HTTPURLResponse)?.statusCode ?? 0)") }
        let actual = try await Task.detached(priority: .utility) { try Checksum.sha256(ofFileAt: got) }.value
        guard actual == Self.fingerprint else { throw Problem(errorDescription: "the file is damaged") }
        try Task.checkCancellation()
        // Older ones are of no use any more.
        for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where old.pathExtension == "model" && old.lastPathComponent.hasPrefix("speech-") {
            try? FileManager.default.removeItem(at: old)
        }
        let place = folder.appendingPathComponent(Self.name)
        try FileManager.default.moveItem(at: got, to: place)
        return place
    }

    /// What it says under the setting.
    var words: String {
        switch state {
        case .missing: return tr("Not on this Mac: no such song was listened to yet.")
        case .waiting: return tr("LyricBar gets it by itself when this Mac is on Wi-Fi or a cable.")
        case .fetching(let done): return String(format: tr("On its way: %.0f%% of %.0f MB."), done * 100, Double(Self.size) / 1_000_000)
        case .ready: return tr("On this Mac and in use.")
        case .failed: return tr("It could not be fetched just now. LyricBar tries again later.")
        }
    }

    /// For Copy Diagnostics.
    var note: String {
        guard Self.isForThisMac else { return "not for this Mac (Intel)" }
        switch state {
        case .missing: return "not here (no song it is of use for yet)"
        case .waiting: return "waiting for a network that may be used"
        case .fetching(let done): return String(format: "being fetched, %.0f%%", done * 100)
        case .ready: return "here"
        case .failed(let why): return "could not be fetched: \(why)"
        }
    }
}

/// True for the first who asks.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var isUsed = false
    func first() -> Bool {
        lock.lock(); defer { lock.unlock() }
        defer { isUsed = true }
        return !isUsed
    }
}

private final class Watcher: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let tell: @Sendable (Double) -> Void
    private var last = 0.0
    init(_ tell: @escaping @Sendable (Double) -> Void) { self.tell = tell }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let done = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        guard done - last >= 0.01 || done >= 1 else { return }
        last = done
        tell(done)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
