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

/// The music app LyricBar follows.
enum MusicApp: String, Codable, CaseIterable, Identifiable, Sendable {
    case spotify
    case appleMusic

    var id: String { rawValue }

    /// The name people know it by, and the one AppleScript addresses.
    var displayName: String {
        switch self {
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        }
    }

    var scriptName: String {
        switch self {
        case .spotify: return "Spotify"
        case .appleMusic: return "Music"
        }
    }

    var bundleID: String {
        switch self {
        case .spotify: return "com.spotify.client"
        case .appleMusic: return "com.apple.Music"
        }
    }

    /// The system-wide announcement the app makes when playback changes.
    var notificationName: String {
        switch self {
        case .spotify: return "com.spotify.client.PlaybackStateChanged"
        case .appleMusic: return "com.apple.Music.playerInfo"
        }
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

// Position is returned in whole milliseconds so no locale-specific number
// formatting is involved.
// Variable names are long and start with "lb" on purpose. Inside a `tell` block,
// AppleScript reads names it knows from Spotify's dictionary or its own vocabulary as
// terminology, and a short name like `st` can stop the whole script from compiling
// (error -2741) on some macOS and Spotify versions.
private func spotifyScriptBody() -> String {
    """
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
    """
}

/// Apple Music's Music app answers the same questions, with the length in seconds and a
/// persistent ID in place of Spotify's track ID. It has no artwork address.
private func musicScriptBody() -> String {
    """
        if player state is stopped then return {"stopped"}
        set lbTrack to missing value
        try
            set lbTrack to current track
        end try
        if lbTrack is missing value then return {"stopped"}
        set lbPlayerState to (player state as string)
        set lbName to name of lbTrack
        set lbArtist to artist of lbTrack
        set lbAlbum to album of lbTrack
        set lbDuration to 0
        try
            set lbDuration to (round ((duration of lbTrack) * 1000))
        end try
        set lbTrackID to lbName & "|" & lbArtist
        try
            set lbTrackID to (persistent ID of lbTrack)
        end try
        -- The position goes last, so it is as fresh as possible when the script returns.
        set lbPositionMs to (round ((player position) * 1000))
        return {lbPlayerState, lbTrackID, lbName, lbArtist, lbAlbum, lbDuration, lbPositionMs, ""}
    """
}

private func playerScript(_ app: MusicApp, timeoutSeconds: Int?) -> String {
    let body = app == .spotify ? spotifyScriptBody() : musicScriptBody()
    // Without a limit, a player that is busy (starting playback, launching, signing in)
    // can keep one request waiting for two minutes, and nothing else gets through meanwhile.
    guard let timeoutSeconds else {
        return "tell application \"\(app.scriptName)\"\n\(body)\nend tell"
    }
    return "tell application \"\(app.scriptName)\"\n    with timeout of \(timeoutSeconds) seconds\n\(body)\n    end timeout\nend tell"
}

private let scriptQueue = DispatchQueue(label: "app.lyricbar.applescript", qos: .userInitiated)
private var cachedScripts: [MusicApp: NSAppleScript] = [:]   // only touched on scriptQueue
private var scriptCompileFailures: [MusicApp: (code: Int, message: String)] = [:]   // only touched on scriptQueue

/// Compiles the player script: with a time limit first, and without one only if the time
/// limit is what the system objected to. Any other failure (the app not reachable yet, say)
/// would fail the same way, so it returns nil and tries again on the next call.
private func makePlayerScript(_ app: MusicApp) -> NSAppleScript? {
    let variants: [Int?] = [5, nil]
    for timeout in variants {
        guard let script = NSAppleScript(source: playerScript(app, timeoutSeconds: timeout)) else { continue }
        var error: NSDictionary?
        if script.compileAndReturnError(&error) {
            scriptCompileFailures[app] = nil
            return script
        }
        let code = (error?["NSAppleScriptErrorNumber"] as? Int) ?? 0
        let message = (error?["NSAppleScriptErrorMessage"] as? String) ?? "unknown error"
        scriptCompileFailures[app] = (code, message)
        guard code == -2740 || code == -2741 else { return nil }
    }
    return nil
}

private func runPlayerScript(_ app: MusicApp) -> FetchResult {
    if cachedScripts[app] == nil {
        cachedScripts[app] = makePlayerScript(app)
    }
    guard let script = cachedScripts[app] else {
        let failure = scriptCompileFailures[app]
        return .failed(code: failure?.code ?? 0, message: failure?.message ?? "The \(app.displayName) script could not be created")
    }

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
    guard count >= 1 else { return .failed(code: 0, message: "\(app.displayName) gave an empty reply") }
    guard count >= 8 else { return .notPlaying }

    func string(_ index: Int) -> String { desc.atIndex(index)?.stringValue ?? "" }
    func integer(_ index: Int) -> Int { Int(desc.atIndex(index)?.int32Value ?? 0) }

    // The position was read by the last of about ten requests to the player, so it is from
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

/// The answer, and how long it took from asking to getting it (including any wait for the
/// queue), which "Copy diagnostics" reports.
private func fetchPlayback(_ app: MusicApp) async -> (result: FetchResult, seconds: TimeInterval) {
    let started = ProcessInfo.processInfo.systemUptime
    let result: FetchResult = await withCheckedContinuation { (continuation: CheckedContinuation<FetchResult, Never>) in
        scriptQueue.async {
            continuation.resume(returning: runPlayerScript(app))
        }
    }
    return (result, ProcessInfo.processInfo.systemUptime - started)
}

/// Permission questions get their own queue. The "ask" form blocks for as long as the
/// macOS prompt is on screen, and it must never hold up the queue that reads playback.
private let permissionQueue = DispatchQueue(label: "app.lyricbar.permission", qos: .userInitiated)

/// Asks macOS whether we may control the music app. With `ask` false it only looks up the
/// answer (noErr allowed, -1743 refused, -1744 not asked yet, -600 the app not
/// running). With `ask` true it shows the permission prompt if the question hasn't
/// been answered yet, and blocks until it is.
private func automationStatus(for app: MusicApp, ask: Bool) async -> OSStatus {
    await withCheckedContinuation { (continuation: CheckedContinuation<OSStatus, Never>) in
        permissionQueue.async {
            let target = NSAppleEventDescriptor(bundleIdentifier: app.bundleID)
            let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
            continuation.resume(returning: status)
        }
    }
}

/// Where LyricBar stands with the macOS "control the music app" permission.
enum PlayerAccess: Equatable, Sendable {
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

/// Watches the music app (Spotify or Apple Music). Playback state comes from AppleScript
/// (needs the one-time Automation permission). If that is denied, Spotify's own distributed
/// notifications still carry the song, though with less detail (no artwork, no seek
/// tracking); Apple Music's carry nothing LyricBar can use without the permission.
@MainActor
final class PlayerMonitor: ObservableObject {
    /// The app being followed. Change it with `select`.
    @Published private(set) var app: MusicApp = .spotify
    private var started = false
    private var notificationObserver: NSObjectProtocol?

    @Published private(set) var snapshot: PlaybackSnapshot?
    @Published private(set) var playerRunning = false
    @Published private(set) var access: PlayerAccess = .unknown
    /// The last thing that went wrong talking to the player, for the diagnostics report.
    @Published private(set) var lastError: String?
    /// What the last quiet permission check returned, for the diagnostics report. Nil
    /// means it has not answered, which is itself worth knowing.
    private(set) var lastAccessStatus: OSStatus?

    private var timer: Timer?
    /// Keeps macOS from slowing this app's timers while no window is showing (paused, or
    /// nothing to display): a throttled poll is a late "lyrics appear after you press play".
    private var activity: NSObjectProtocol?
    private var lastReplyAt: TimeInterval?
    private var lastRoundTrip: TimeInterval = 0
    private var slowestRoundTrip: TimeInterval = 0
    private var failedRequests = 0
    private var timedOutRequests = 0
    private var notificationsSeen = 0
    private var lastNotificationAt: TimeInterval?
    /// When Spotify last announced that it started playing.
    private var lastPlayAnnouncedAt: TimeInterval?
    private var requestStartedAt: TimeInterval = 0
    private var inFlight = false
    private var accessBusy = false          // a permission check or prompt is in progress
    private var askedThisLaunch = false
    private var nextAccessCheck: TimeInterval = 0
    private var startedAt: TimeInterval = 0

    func start() {
        started = true
        startedAt = ProcessInfo.processInfo.systemUptime
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Following the music app so lyrics stay in time"
        )
        observeNotifications()
        let t = Timer(timeInterval: 1.0, target: self, selector: #selector(pollTimerFired), userInfo: nil, repeats: true)
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
        poll()
    }

    private func observeNotifications() {
        let center = DistributedNotificationCenter.default()
        center.removeObserver(self)
        center.addObserver(
            self,
            selector: #selector(playbackChanged(_:)),
            name: NSNotification.Name(app.notificationName),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    /// Follows a different music app. What was known about the old one is forgotten, and
    /// the permission to read the new one is looked up afresh.
    func select(_ newApp: MusicApp) {
        guard newApp != app else { return }
        EventLog.shared.note("now following \(newApp.displayName) (was \(app.displayName))")
        app = newApp
        snapshot = nil
        playerRunning = false
        access = .unknown
        lastError = nil
        lastAccessStatus = nil
        lastPlayAnnouncedAt = nil
        lastNotificationAt = nil
        inFlight = false
        accessBusy = false
        askedThisLaunch = false
        nextAccessCheck = 0
        startedAt = ProcessInfo.processInfo.systemUptime
        if started {
            observeNotifications()
            poll()
        }
    }

    @objc private func pollTimerFired() { poll() }

    /// Asks the music app what is playing right now, without waiting for the next tick.
    func refreshNow() { poll() }

    @objc private func playbackChanged(_ note: Notification) {
        notificationsSeen += 1
        lastNotificationAt = ProcessInfo.processInfo.systemUptime
        // Spotify announces a play, pause, seek or track change the instant it happens, with
        // the song and the position. Use that straight away so lyrics load and appear
        // without waiting for the next poll; the AppleScript answer that follows only adds
        // detail (artwork) and a more exact position. Apple Music's announcement has no
        // position, so it only means "ask now".
        if app == .spotify { applyNotification(note.userInfo) }
        if access == .granted { poll() }
    }

    private func poll() {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
        if playerRunning != running {
            playerRunning = running
            EventLog.shared.note(running ? "\(app.displayName) started" : "\(app.displayName) quit")
        }
        guard running else {
            if snapshot != nil { snapshot = nil }
            nextAccessCheck = 0
            return
        }

        // Only talk to the player through AppleScript once macOS has said yes. Until then
        // we look up the answer without prompting, ask once, and meanwhile follow
        // Spotify's own notifications (Apple Music has none we can use).
        //
        // The quiet check normally answers in a few milliseconds. If it has not answered
        // after a few seconds (seen after an update, when it stayed silent for good), ask
        // the player directly. A reply proves we may read it, and an error says why not.
        let waitedLongEnough = ProcessInfo.processInfo.systemUptime - startedAt > 3
        let askDirectly = access == .unknown && waitedLongEnough
        guard access == .granted || askDirectly else {
            refreshAccessIfDue()
            return
        }
        if askDirectly { refreshAccessIfDue() }

        guard !inFlight else { return }
        inFlight = true
        requestStartedAt = ProcessInfo.processInfo.systemUptime
        let asked = app
        Task { [weak self] in
            let answer = await fetchPlayback(asked)
            guard let self, self.app == asked else { return }   // the person switched apps meanwhile
            self.apply(answer.result, seconds: answer.seconds)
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
        let asked = app
        Task { [weak self] in
            let status = await automationStatus(for: asked, ask: false)
            guard let self, self.app == asked else { return }
            self.applyAccess(status, asked: false)
        }
    }

    /// Shows the macOS permission prompt (if it hasn't been answered yet).
    func requestAccess() {
        guard !accessBusy, playerRunning else { return }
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
        let asked = app
        Task { [weak self] in
            let status = await automationStatus(for: asked, ask: true)
            guard let self, self.app == asked else { return }
            self.applyAccess(status, asked: true)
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
            if access == .waiting { access = .notAsked }   // the player wasn't ready; try again shortly
        default:
            if access == .waiting { access = .notAsked }
            lastError = "Permission check returned \(status)"
        }
    }

    private func apply(_ result: FetchResult, seconds: TimeInterval) {
        inFlight = false
        // The player announced a change while this request was on its way, so its answer may
        // describe the moment before. Keep what the notification said and ask again.
        let outdated = (lastNotificationAt ?? 0) > requestStartedAt
        lastReplyAt = ProcessInfo.processInfo.systemUptime
        lastRoundTrip = seconds
        slowestRoundTrip = max(slowestRoundTrip, seconds)
        if case .failed(let code, _) = result {
            failedRequests += 1
            if code == -1712 { timedOutRequests += 1 }
        }
        switch result {
        case .denied:
            // Permission was taken away (or refused) after we had it.
            access = .denied
        case .failed(let code, let message):
            if code == -1744 {
                access = .notAsked
            } else if code != -600 {
                // -600 just means the player quit between our check and the call.
                let text = "AppleScript error \(code): \(message)"
                if lastError != text { EventLog.shared.note("\(app.displayName) didn't answer properly: \(text)") }
                lastError = text
            }
        case .notPlaying:
            lastError = nil
            if access != .granted { access = .granted }     // an answer proves we may read the player
            if outdated { poll(); return }
            // After a long pause Spotify can say "stopped" for a moment right after announcing
            // that it started playing, while it loads the song. Trust the announcement for a few
            // seconds; the next poll tells the truth if it really stopped.
            if snapshot != nil, let announced = lastPlayAnnouncedAt,
               ProcessInfo.processInfo.systemUptime - announced < 3 {
                EventLog.shared.note("\(app.displayName) said stopped right after announcing play; keeping the song for now")
                return
            }
            if snapshot != nil {
                EventLog.shared.note("\(app.displayName) says nothing is playing")
                snapshot = nil
            }
        case .playback(let raw):
            lastError = nil
            if access != .granted { access = .granted }
            if outdated { poll(); return }
            snapshot = PlaybackSnapshot(
                trackID: app == .appleMusic ? "applemusic:" + raw.trackID : raw.trackID,
                title: raw.title,
                artist: raw.artist,
                album: raw.album,
                // Reported in milliseconds; anything under 1000 can only be seconds.
                duration: raw.durationMs >= 1000 ? Double(raw.durationMs) / 1000 : Double(raw.durationMs),
                artworkURL: raw.artwork.isEmpty ? nil : URL(string: raw.artwork),
                isPlaying: raw.state == "playing",
                position: Double(raw.positionMs) / 1000,
                sampledAt: raw.sampledAt
            )
        }
    }

    /// What the last requests to the player looked like, for "Copy diagnostics".
    func diagnosticLines() -> [String] {
        let now = ProcessInfo.processInfo.systemUptime
        var out: [String] = []
        if let lastReplyAt {
            out.append(String(format: "%@ last answered %.1f s ago, in %.0f ms (slowest %.0f ms; %d failed requests, %d timed out)",
                              app.displayName, now - lastReplyAt, lastRoundTrip * 1000, slowestRoundTrip * 1000, failedRequests, timedOutRequests))
        } else {
            out.append("\(app.displayName) has not answered LyricBar yet")
        }
        let last = lastNotificationAt.map { String(format: ", the last %.0f s ago", now - $0) } ?? ""
        out.append("\(app.displayName) notifications seen: \(notificationsSeen)\(last)")
        out.append("Background activity held: \(activity != nil ? "yes" : "no")")
        return out
    }

    private func applyNotification(_ info: [AnyHashable: Any]?) {
        guard let info else { return }
        let state = info["Player State"] as? String ?? ""
        EventLog.shared.note("Spotify announced: \(state.isEmpty ? "(no state)" : state), \(info["Name"] as? String ?? "no title")")
        if state == "Stopped" {
            snapshot = nil
            return
        }
        let id = info["Track ID"] as? String ?? ""
        guard !id.isEmpty else { return }
        if state == "Playing" { lastPlayAnnouncedAt = ProcessInfo.processInfo.systemUptime }
        let position = (info["Playback Position"] as? NSNumber)?.doubleValue ?? 0
        let durationMs = (info["Duration"] as? NSNumber)?.doubleValue ?? 0
        snapshot = PlaybackSnapshot(
            trackID: id,
            title: info["Name"] as? String ?? "",
            artist: info["Artist"] as? String ?? "",
            album: info["Album"] as? String ?? "",
            duration: durationMs / 1000,
            artworkURL: snapshot?.trackID == id ? snapshot?.artworkURL : nil,
            isPlaying: state == "Playing",
            position: position,
            sampledAt: ProcessInfo.processInfo.systemUptime
        )
    }
}
