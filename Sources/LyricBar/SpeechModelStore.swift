// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Combine
import Foundation
import LyricBarCore
import Network

/// The large network for hearing words (`SpeechNet`), used for songs in Chinese, Japanese and Korean, and for others while the Mac is
/// plugged in. It is several times the size of the app, so it is only fetched when somebody turns it on in Settings, and thrown away
/// when they turn it off. The small networks, which are in the app, do the work without it.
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

    /// A new network gets a new name.
    private nonisolated static let name = "speech-2.model"
    /// The same network, stored less tightly, as versions up to 0.7.69 fetched it (190 MB). It hears as well, so who has it keeps it:
    /// nothing is fetched again unasked. Turning the setting off and on again brings the small one.
    private nonisolated static let olderName = "speech-1.model"
    private static let size = 77_869_344
    private static let fingerprint = "74f74aa1e95989e569a3360c497eb28df6503c4c986add5497d35e6f145fbebd"
    private static let source = URL(string: "https://github.com/ethanyen-nthu/LyricBar/releases/download/speech-2/speech-2.model")!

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
        guard isForThisMac, let folder else { return nil }
        return [name, olderName].map { folder.appendingPathComponent($0) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private var work: Task<Void, Never>?
    private var cancellable: AnyCancellable?

    /// Whether it is on this Mac because a version up to 0.7.67 fetched it unasked. True once at most.
    static func isLeftFromBefore() -> Bool {
        let key = "speechModelIsAskedFor"
        guard !UserDefaults.standard.bool(forKey: key) else { return false }
        UserDefaults.standard.set(true, forKey: key)
        return file != nil
    }

    /// Follows the setting: fetches the network when it is turned on, throws it away when it is turned off.
    func follow(_ wanted: AnyPublisher<Bool, Never>) {
        guard Self.isForThisMac else { return }
        var isLaunch = true
        cancellable = wanted.removeDuplicates().sink { [weak self] on in
            // Somebody who has just turned it on is looking; at launch the app has better things to do.
            if on { self?.start(after: isLaunch ? 20 : 0) } else { self?.discard() }
            isLaunch = false
        }
    }

    private func start(after seconds: UInt64) {
        if Self.file != nil { state = .ready; return }
        guard work == nil else { return }
        state = .waiting
        work = Task { [weak self] in
            var pause = seconds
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
        guard let folder = Self.folder else { return }
        for name in [Self.name, Self.olderName] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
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
        guard free > 1_000_000_000 else { throw Problem(errorDescription: "less than 1 GB is free on this Mac") }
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
        case .missing: return tr("Not downloaded.")
        case .waiting: return tr("The download starts when this Mac is on Wi-Fi or a cable.")
        case .fetching(let done): return String(format: tr("On its way: %.0f%% of %.0f MB."), done * 100, Double(Self.size) / 1_000_000)
        case .ready: return tr("On this Mac and in use.")
        case .failed: return tr("It could not be fetched just now. LyricBar tries again later.")
        }
    }

    /// For Copy Diagnostics.
    var note: String {
        guard Self.isForThisMac else { return "not for this Mac (Intel)" }
        switch state {
        case .missing: return "not here"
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
