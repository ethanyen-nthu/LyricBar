import AppKit
import Combine

struct PlaybackSnapshot: Equatable {
    var trackID: String
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var artworkURL: URL?
    var isPlaying: Bool
    var position: TimeInterval      // seconds, as of `sampledAt`
    var sampledAt: TimeInterval     // ProcessInfo.systemUptime when sampled

    /// Where playback is now, extrapolated from the last sample.
    func position(at uptime: TimeInterval) -> TimeInterval {
        guard isPlaying else { return position }
        let p = position + max(0, uptime - sampledAt)
        return duration > 0 ? min(p, duration) : p
    }
}

// MARK: - AppleScript bridge (runs off the main thread)

private struct RawPlayback: Sendable {
    var state: String
    var trackID: String
    var title: String
    var artist: String
    var album: String
    var durationMs: Int
    var positionMs: Int
    var artwork: String
}

private enum FetchResult: Sendable {
    case notPlaying
    case playback(RawPlayback)
    case denied
    case failed(code: Int, message: String)
}

private let spotifyBundleID = "com.spotify.client"

// Position is returned in whole milliseconds so no locale-specific number
// formatting is involved.
private let spotifyScriptSource = """
tell application "Spotify"
    if player state is stopped then return {"stopped"}
    set t to current track
    set st to (player state as string)
    set pos to (round ((player position) * 1000))
    set art to ""
    try
        set art to artwork url of t
    end try
    return {st, id of t, name of t, artist of t, album of t, duration of t, pos, art}
end tell
"""

private let scriptQueue = DispatchQueue(label: "app.lyricbar.applescript", qos: .userInitiated)
private var cachedScript: NSAppleScript?   // only touched on scriptQueue

private func runSpotifyScript() -> FetchResult {
    if cachedScript == nil {
        cachedScript = NSAppleScript(source: spotifyScriptSource)
    }
    guard let script = cachedScript else { return .failed(code: 0, message: "The Spotify script could not be created") }

    var error: NSDictionary?
    let desc = script.executeAndReturnError(&error)
    if let error {
        let code = (error["NSAppleScriptErrorNumber"] as? Int) ?? 0
        if code == -1743 { return .denied }
        let message = (error["NSAppleScriptErrorMessage"] as? String) ?? "unknown error"
        return .failed(code: code, message: message)
    }

    let count = desc.numberOfItems
    guard count >= 1 else { return .failed(code: 0, message: "Spotify gave an empty reply") }
    guard count >= 8 else { return .notPlaying }

    func string(_ index: Int) -> String { desc.atIndex(index)?.stringValue ?? "" }
    func integer(_ index: Int) -> Int { Int(desc.atIndex(index)?.int32Value ?? 0) }

    return .playback(RawPlayback(
        state: string(1),
        trackID: string(2),
        title: string(3),
        artist: string(4),
        album: string(5),
        durationMs: integer(6),
        positionMs: integer(7),
        artwork: string(8)
    ))
}

private func fetchPlayback() async -> FetchResult {
    await withCheckedContinuation { (continuation: CheckedContinuation<FetchResult, Never>) in
        scriptQueue.async {
            continuation.resume(returning: runSpotifyScript())
        }
    }
}

/// Asks macOS whether we may control Spotify, showing the permission prompt if the
/// question hasn't been asked yet. Blocks while the prompt is up, so it runs on
/// the script queue. Returns noErr when allowed, -1743 when refused, -600 when
/// Spotify isn't running.
private func askAutomationPermission() async -> OSStatus {
    await withCheckedContinuation { (continuation: CheckedContinuation<OSStatus, Never>) in
        scriptQueue.async {
            let target = NSAppleEventDescriptor(bundleIdentifier: spotifyBundleID)
            let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
            continuation.resume(returning: status)
        }
    }
}

// MARK: - Monitor

/// Watches the Spotify desktop app. Playback state comes from AppleScript
/// (needs the one-time Automation permission). If that is denied we fall back to
/// Spotify's own distributed notifications, which need no permission but carry
/// less detail (no artwork, no seek tracking).
@MainActor
final class SpotifyMonitor: ObservableObject {
    static let bundleID = spotifyBundleID

    @Published private(set) var snapshot: PlaybackSnapshot?
    @Published private(set) var spotifyRunning = false
    @Published private(set) var automationDenied = false
    /// The last thing that went wrong talking to Spotify, for the diagnostics report.
    @Published private(set) var lastError: String?

    private var timer: Timer?
    private var inFlight = false
    private var permissionAsked = false

    func start() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(playbackChanged(_:)),
            name: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
        let t = Timer(timeInterval: 1.0, target: self, selector: #selector(pollTimerFired), userInfo: nil, repeats: true)
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
        poll()
    }

    @objc private func pollTimerFired() { poll() }

    @objc private func playbackChanged(_ note: Notification) {
        if automationDenied {
            applyNotification(note.userInfo)
        } else {
            poll()
        }
    }

    private func poll() {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
        if spotifyRunning != running { spotifyRunning = running }
        guard running else {
            if snapshot != nil { snapshot = nil }
            return
        }

        // Ask for permission up front, so the macOS prompt appears as soon as Spotify
        // is open instead of depending on the first script call.
        if !permissionAsked {
            permissionAsked = true
            Task { [weak self] in
                let status = await askAutomationPermission()
                self?.applyPermission(status)
            }
        }

        guard !inFlight else { return }
        inFlight = true
        Task { [weak self] in
            let result = await fetchPlayback()
            self?.apply(result)
        }
    }

    private func applyPermission(_ status: OSStatus) {
        switch status {
        case 0:
            automationDenied = false
        case -1743:
            automationDenied = true
        case -600:
            permissionAsked = false      // Spotify wasn't ready; ask again on a later poll
        default:
            lastError = "Permission check returned \(status)"
        }
    }

    private func apply(_ result: FetchResult) {
        inFlight = false
        switch result {
        case .denied:
            automationDenied = true
        case .failed(let code, let message):
            // -600 just means Spotify quit between our check and the call.
            if code != -600 { lastError = "AppleScript error \(code): \(message)" }
        case .notPlaying:
            automationDenied = false
            lastError = nil
            if snapshot != nil { snapshot = nil }
        case .playback(let raw):
            automationDenied = false
            lastError = nil
            snapshot = PlaybackSnapshot(
                trackID: raw.trackID,
                title: raw.title,
                artist: raw.artist,
                album: raw.album,
                // Spotify reports milliseconds; anything under 1000 can only be seconds.
                duration: raw.durationMs >= 1000 ? Double(raw.durationMs) / 1000 : Double(raw.durationMs),
                artworkURL: URL(string: raw.artwork),
                isPlaying: raw.state == "playing",
                position: Double(raw.positionMs) / 1000,
                sampledAt: ProcessInfo.processInfo.systemUptime
            )
        }
    }

    private func applyNotification(_ info: [AnyHashable: Any]?) {
        guard let info else { return }
        let state = info["Player State"] as? String ?? ""
        if state == "Stopped" {
            snapshot = nil
            return
        }
        let id = info["Track ID"] as? String ?? ""
        guard !id.isEmpty else { return }
        let position = (info["Playback Position"] as? NSNumber)?.doubleValue ?? 0
        let durationMs = (info["Duration"] as? NSNumber)?.doubleValue ?? 0
        snapshot = PlaybackSnapshot(
            trackID: id,
            title: info["Name"] as? String ?? "",
            artist: info["Artist"] as? String ?? "",
            album: info["Album"] as? String ?? "",
            duration: durationMs / 1000,
            artworkURL: nil,
            isPlaying: state == "Playing",
            position: position,
            sampledAt: ProcessInfo.processInfo.systemUptime
        )
    }
}
