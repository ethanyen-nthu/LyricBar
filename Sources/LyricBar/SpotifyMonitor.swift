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
    /// ProcessInfo.systemUptime at the moment Spotify answered with the position.
    var sampledAt: TimeInterval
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
// Variable names are long and start with "lb" on purpose. Inside a `tell` block,
// AppleScript reads names it knows from Spotify's dictionary or its own vocabulary as
// terminology, and a short name like `st` can stop the whole script from compiling
// (error -2741) on some macOS and Spotify versions.
private let spotifyScriptSource = """
tell application "Spotify"
    if player state is stopped then return {"stopped"}
    set lbTrack to current track
    set lbPlayerState to (player state as string)
    set lbTrackID to id of lbTrack
    set lbName to name of lbTrack
    set lbArtist to artist of lbTrack
    set lbAlbum to album of lbTrack
    set lbDuration to duration of lbTrack
    set lbArtworkURL to ""
    try
        set lbArtworkURL to artwork url of lbTrack
    end try
    -- The position goes last, so it is as fresh as possible when the script returns.
    set lbPositionMs to (round ((player position) * 1000))
    return {lbPlayerState, lbTrackID, lbName, lbArtist, lbAlbum, lbDuration, lbPositionMs, lbArtworkURL}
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
    let started = ProcessInfo.processInfo.systemUptime
    let desc = script.executeAndReturnError(&error)
    let finished = ProcessInfo.processInfo.systemUptime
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

    // The position was read by the last of about ten requests to Spotify, so it is from
    // shortly before the answer arrived, not from when the answer was handled.
    let roundTrip = max(0, finished - started)
    let sampledAt = finished - min(0.08, roundTrip / 12)

    return .playback(RawPlayback(
        state: string(1),
        trackID: string(2),
        title: string(3),
        artist: string(4),
        album: string(5),
        durationMs: integer(6),
        positionMs: integer(7),
        artwork: string(8),
        sampledAt: sampledAt
    ))
}

private func fetchPlayback() async -> FetchResult {
    await withCheckedContinuation { (continuation: CheckedContinuation<FetchResult, Never>) in
        scriptQueue.async {
            continuation.resume(returning: runSpotifyScript())
        }
    }
}

/// Permission questions get their own queue. The "ask" form blocks for as long as the
/// macOS prompt is on screen, and it must never hold up the queue that reads playback.
private let permissionQueue = DispatchQueue(label: "app.lyricbar.permission", qos: .userInitiated)

/// Asks macOS whether we may control Spotify. With `ask` false it only looks up the
/// answer (noErr allowed, -1743 refused, -1744 not asked yet, -600 Spotify not
/// running). With `ask` true it shows the permission prompt if the question hasn't
/// been answered yet, and blocks until it is.
private func automationStatus(ask: Bool) async -> OSStatus {
    await withCheckedContinuation { (continuation: CheckedContinuation<OSStatus, Never>) in
        permissionQueue.async {
            let target = NSAppleEventDescriptor(bundleIdentifier: spotifyBundleID)
            let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
            continuation.resume(returning: status)
        }
    }
}

/// Where LyricBar stands with the macOS "control Spotify" permission.
enum SpotifyAccess: Equatable, Sendable {
    case unknown      // not checked yet
    case granted
    case notAsked     // macOS hasn't been asked yet
    case waiting      // the prompt has been requested and has no answer yet
    case denied

    var isMissing: Bool {
        switch self {
        case .notAsked, .waiting, .denied: return true
        case .unknown, .granted: return false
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
    @Published private(set) var access: SpotifyAccess = .unknown
    /// The last thing that went wrong talking to Spotify, for the diagnostics report.
    @Published private(set) var lastError: String?
    /// What the last quiet permission check returned, for the diagnostics report. Nil
    /// means it has not answered, which is itself worth knowing.
    private(set) var lastAccessStatus: OSStatus?

    private var timer: Timer?
    private var inFlight = false
    private var accessBusy = false          // a permission check or prompt is in progress
    private var askedThisLaunch = false
    private var nextAccessCheck: TimeInterval = 0
    private var startedAt: TimeInterval = 0

    func start() {
        startedAt = ProcessInfo.processInfo.systemUptime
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

    /// Asks Spotify what is playing right now, without waiting for the next tick.
    func refreshNow() { poll() }

    @objc private func playbackChanged(_ note: Notification) {
        if access == .granted {
            poll()
        }
        // Without permission, or when asking Spotify keeps failing, Spotify's own
        // notification still says what is playing, so lyrics keep working.
        if access != .granted || lastError != nil {
            applyNotification(note.userInfo)
        }
    }

    private func poll() {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
        if spotifyRunning != running { spotifyRunning = running }
        guard running else {
            if snapshot != nil { snapshot = nil }
            nextAccessCheck = 0
            return
        }

        // Only talk to Spotify through AppleScript once macOS has said yes. Until then
        // we look up the answer without prompting, ask once, and meanwhile follow
        // Spotify's own notifications.
        //
        // The quiet check normally answers in a few milliseconds. If it has not answered
        // after a few seconds (seen after an update, when it stayed silent for good), ask
        // Spotify directly. A reply proves we may read it, and an error says why not.
        let waitedLongEnough = ProcessInfo.processInfo.systemUptime - startedAt > 3
        let askDirectly = access == .unknown && waitedLongEnough
        guard access == .granted || askDirectly else {
            refreshAccessIfDue()
            return
        }
        if askDirectly { refreshAccessIfDue() }

        guard !inFlight else { return }
        inFlight = true
        Task { [weak self] in
            let result = await fetchPlayback()
            self?.apply(result)
        }
    }

    /// Looks up the permission state (no prompt) every couple of seconds, so a change made
    /// in System Settings is picked up without restarting. The first time macOS reports
    /// that it hasn't been asked, this asks.
    private func refreshAccessIfDue() {
        guard !accessBusy else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= nextAccessCheck else { return }
        nextAccessCheck = now + 2
        accessBusy = true
        Task { [weak self] in
            let status = await automationStatus(ask: false)
            self?.applyAccess(status, asked: false)
        }
    }

    /// Shows the macOS permission prompt (if it hasn't been answered yet).
    func requestAccess() {
        guard !accessBusy, spotifyRunning else { return }
        askedThisLaunch = true
        accessBusy = true
        access = .waiting
        // An agent app has no windows of its own to bring forward; activating makes
        // sure the system prompt comes up in front instead of behind other apps.
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        Task { [weak self] in
            let status = await automationStatus(ask: true)
            self?.applyAccess(status, asked: true)
        }
    }

    private func applyAccess(_ status: OSStatus, asked: Bool) {
        accessBusy = false
        lastAccessStatus = status
        switch status {
        case 0:
            access = .granted
            lastError = nil
            inFlight = false
            poll()
        case -1743:
            access = .denied
        case -1744:
            access = .notAsked
            if !askedThisLaunch { requestAccess() }
        case -600:
            if access == .waiting { access = .notAsked }   // Spotify wasn't ready; try again shortly
        default:
            if access == .waiting { access = .notAsked }
            lastError = "Permission check returned \(status)"
        }
    }

    private func apply(_ result: FetchResult) {
        inFlight = false
        switch result {
        case .denied:
            // Permission was taken away (or refused) after we had it.
            access = .denied
        case .failed(let code, let message):
            if code == -1744 {
                access = .notAsked
            } else if code != -600 {
                // -600 just means Spotify quit between our check and the call.
                lastError = "AppleScript error \(code): \(message)"
            }
        case .notPlaying:
            lastError = nil
            if access != .granted { access = .granted }     // an answer proves we may read Spotify
            if snapshot != nil { snapshot = nil }
        case .playback(let raw):
            lastError = nil
            if access != .granted { access = .granted }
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
                sampledAt: raw.sampledAt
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
