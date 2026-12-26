// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import Combine
import LyricBarCore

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
    /// How fast it plays, 1 for normal. Only a video in a browser can be anything else.
    var rate: Double = 1

    /// Whether this only says again what `earlier` did: the same song, going on as expected. Then nothing has to be drawn anew.
    func onlyRepeats(_ earlier: PlaybackSnapshot) -> Bool {
        var same = self
        same.position = earlier.position
        same.sampledAt = earlier.sampledAt
        return same == earlier && abs(position(at: sampledAt) - earlier.position(at: sampledAt)) < 0.04
    }

    /// Where playback is now, extrapolated from the last sample.
    func position(at uptime: TimeInterval) -> TimeInterval {
        guard isPlaying else { return position }
        return PlaybackClock.advance(position: position, elapsed: uptime - sampledAt, rate: rate, duration: duration)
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
/// persistent ID in place of Spotify's track ID. It has no artwork address; its artwork
/// comes separately, as image data (`readMusicArtwork`), once per song.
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

let scriptQueue = DispatchQueue(label: "app.lyricbar.applescript", qos: .userInitiated)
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

/// The Music app's artwork for the current song, as image bytes, with the persistent ID it
/// belongs to so a song change in between can't mix them up. Nil when there is none. Runs on
/// `scriptQueue`, like every other request to the player.
private func readMusicArtwork() -> (id: String, data: Data)? {
    let source = """
    tell application "Music"
        with timeout of 5 seconds
            try
                set lbTrack to current track
                set lbTrackID to persistent ID of lbTrack
                set lbArtwork to raw data of artwork 1 of lbTrack
                return {lbTrackID, lbArtwork}
            end try
        end timeout
    end tell
    return {}
    """
    guard let script = NSAppleScript(source: source) else { return nil }
    var error: NSDictionary?
    let desc = script.executeAndReturnError(&error)
    guard error == nil, desc.numberOfItems >= 2,
          let id = desc.atIndex(1)?.stringValue, !id.isEmpty,
          let data = desc.atIndex(2)?.data, data.count > 100, data.count < 12_000_000 else { return nil }
    return (id, data)
}

/// Saves artwork to the cache folder and returns the file, so a song's artwork can be
/// loaded like Spotify's, from a URL. Old files are cleared once there are many.
private func saveMusicArtwork(_ data: Data, key: String) -> URL? {
    let fileManager = FileManager.default
    guard let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
    let folder = base.appendingPathComponent("LyricBar/MusicArtwork", isDirectory: true)
    try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
    let name = key.filter { $0.isLetter || $0.isNumber }
    guard !name.isEmpty else { return nil }
    if let files = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil), files.count > 40 {
        for file in files { try? fileManager.removeItem(at: file) }
    }
    let file = folder.appendingPathComponent(name + ".img")
    do { try data.write(to: file, options: .atomic) } catch { return nil }
    return file
}

/// Asks the music app to jump to a position. Both Spotify and Music let other apps set it.
/// Runs on `scriptQueue`.
private func runSeekScript(_ app: MusicApp, to seconds: TimeInterval) {
    let position = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), seconds)
    let source = "tell application \"\(app.scriptName)\"\n    with timeout of 5 seconds\n        set player position to \(position)\n    end timeout\nend tell"
    guard let script = NSAppleScript(source: source) else { return }
    var error: NSDictionary?
    script.executeAndReturnError(&error)
}

/// Presses play/pause, next or back in the music app. Only if the app is already running:
/// a command sent to a closed app would open it. Runs on `scriptQueue`.
private func runTransportScript(_ app: MusicApp, _ command: String) {
    let source = "if application \"\(app.scriptName)\" is running then\n    tell application \"\(app.scriptName)\"\n        with timeout of 5 seconds\n            \(command)\n        end timeout\n    end tell\nend if"
    guard let script = NSAppleScript(source: source) else { return }
    var error: NSDictionary?
    script.executeAndReturnError(&error)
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
    /// Music gives artwork as image data, so it is saved to a file once per song, found here
    /// by the song's ID. A few tries per song, one at a time, in case the first comes too early.
    private var musicArtwork: [String: URL] = [:]
    private var musicArtworkAttempts: [String: Int] = [:]
    private var musicArtworkBusy = false
    /// Spotify can keep reporting one position while it says it is playing. Such reads are ignored
    /// (the lyrics keep counting from the last read that moved) and counted for the diagnostics.
    private var positionGuard = FrozenPositionGuard()
    private var positionFrozen = false
    private var frozenReads = 0
    /// Answers set aside because the player announced a change while they were on the way.
    private var consecutiveOutdated = 0
    /// When LyricBar last told the player to jump, so an answer that was on its way before the
    /// jump is not taken for the new position.
    private var lastSeekAt: TimeInterval = 0
    /// What each music app last announced ("Playing", "Paused", "Stopped"). Announcements need
    /// no permission, so this is how LyricBar notices the app it is not following starting to play.
    private var lastAnnouncedState: [MusicApp: String] = [:]
    private var lastAutoSwitchAt: TimeInterval?
    /// Whether to move over to the other music app when it is the one playing.
    var followPlayingApp = true
    /// Called when the other app is playing and the followed one is not; the owner changes the
    /// setting (so the choice sticks) and tells the person.
    var onFollowSuggestion: ((MusicApp) -> Void)?
    /// The other music app, while it is open and playing.
    @Published private(set) var otherPlayingApp: MusicApp?
    /// How far each answer from the player was from where the clock said playback should be
    /// (seconds, answer minus clock), the last few dozen. Only for the diagnostics: it shows
    /// whether the player's reported position is steady or jumps around.
    private var positionErrors: [Double] = []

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
        // Both apps are listened to: the followed one drives the lyrics, and the other one
        // only tells LyricBar when it starts playing (see `evaluateFollow`).
        let center = DistributedNotificationCenter.default()
        center.removeObserver(self)
        for music in MusicApp.allCases {
            center.addObserver(
                self,
                selector: #selector(playbackChanged(_:)),
                name: NSNotification.Name(music.notificationName),
                object: nil,
                suspensionBehavior: .deliverImmediately
            )
        }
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
        // Forget what the apps announced, so picking an app by hand isn't undone at once
        // because the other one happens to be playing. Its next announcement counts again.
        lastAnnouncedState = [:]
        otherPlayingApp = nil
        positionGuard.reset()
        positionFrozen = false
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

    private var beats = 0

    /// Every second while something plays. A paused player is asked every third: it announces by itself when it goes on.
    @objc private func pollTimerFired() {
        beats += 1
        let isResting = access == .granted && lastError == nil && !(snapshot?.isPlaying ?? false) && lastReplyAt != nil
        guard !isResting || beats >= 3 else { return }
        beats = 0
        poll()
    }

    /// Asks the music app what is playing right now, without waiting for the next tick.
    func refreshNow() { poll() }

    /// Jumps the song being followed to `seconds`, and shows the new position at once instead of
    /// waiting for the player's next answer.
    func seek(to seconds: TimeInterval) {
        guard seconds.isFinite, seconds >= 0, var current = snapshot else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let limit = current.duration > 1 ? current.duration - 0.5 : seconds
        let target = min(seconds, limit)
        current.position = target
        current.sampledAt = now
        snapshot = current
        lastSeekAt = now
        positionGuard.reset()
        positionFrozen = false
        EventLog.shared.note(String(format: "jumped to %.1f s on a click", target))
        let asked = app
        scriptQueue.async { runSeekScript(asked, to: target) }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            self?.refreshNow()
        }
    }

    /// Play or pause, shown at once instead of when the player next answers.
    func togglePlayPause() {
        guard var current = snapshot else { return }
        let now = ProcessInfo.processInfo.systemUptime
        current.position = current.position(at: now)
        current.sampledAt = now
        current.isPlaying.toggle()
        snapshot = current
        lastSeekAt = now
        positionGuard.reset()
        positionFrozen = false
        EventLog.shared.note(current.isPlaying ? "play pressed in the panel" : "pause pressed in the panel")
        send("playpause")
        refreshSoon()
    }

    /// The next song, or the one before (a song well under way starts over first, as the app itself does).
    func skip(forward: Bool) {
        guard snapshot != nil else { return }
        lastSeekAt = ProcessInfo.processInfo.systemUptime
        positionGuard.reset()
        positionFrozen = false
        EventLog.shared.note(forward ? "next song pressed in the panel" : "previous song pressed in the panel")
        send(forward ? "next track" : "previous track")
        refreshSoon()
    }

    /// The self-test has no music app, so it takes the commands in its place.
    var transportForTesting: ((String) -> Void)?

    private func send(_ command: String) {
        if let transportForTesting {
            transportForTesting(command)
            return
        }
        let asked = app
        scriptQueue.async { runTransportScript(asked, command) }
    }

    /// Asks the player again a moment after a press, and once more when it has surely changed.
    private func refreshSoon() {
        Task { [weak self] in
            for delay in [400_000_000, 1_200_000_000] as [UInt64] {
                try? await Task.sleep(nanoseconds: delay)
                self?.refreshNow()
            }
        }
    }

    @objc private func playbackChanged(_ note: Notification) {
        if suspended { return }
        let source = MusicApp.allCases.first { $0.notificationName == note.name.rawValue }
        if let source {
            let state = note.userInfo?["Player State"] as? String ?? ""
            if !state.isEmpty { lastAnnouncedState[source] = state }
            if source != app {
                evaluateFollow()
                return
            }
        }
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

    /// Moves over to the other music app when it is playing and the followed one is not, and
    /// keeps `otherPlayingApp` up to date for the menu.
    private func evaluateFollow() {
        guard let other = MusicApp.allCases.first(where: { $0 != app }) else { return }
        let otherRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: other.bundleID).isEmpty
        let otherState = lastAnnouncedState[other]
        let target: MusicApp? = FollowRule.otherIsPlaying(otherRunning: otherRunning, otherLastState: otherState) ? other : nil
        if otherPlayingApp != target { otherPlayingApp = target }
        let now = ProcessInfo.processInfo.systemUptime
        let shouldSwitch = FollowRule.shouldSwitch(
            enabled: followPlayingApp,
            otherRunning: otherRunning,
            otherLastState: otherState,
            currentRunning: playerRunning,
            currentPlaying: snapshot?.isPlaying == true,
            sinceLastSwitch: lastAutoSwitchAt.map { now - $0 } ?? .infinity
        )
        guard shouldSwitch else { return }
        lastAutoSwitchAt = now
        EventLog.shared.note("\(other.displayName) is playing and \(app.displayName) is not; following \(other.displayName)")
        onFollowSuggestion?(other)
    }

    /// The self-test (`--self-test`) has no music app to ask, so it plays songs by handing the
    /// monitor a snapshot and switching polling off (a poll finding no player would clear it).
    var pollingPausedForTesting = false

    /// The master switch is off: the music app is not asked anything and nothing is announced.
    private(set) var suspended = false

    func setSuspended(_ on: Bool) {
        guard on != suspended else { return }
        suspended = on
        if on {
            EventLog.shared.note("LyricBar switched off: no longer asking \(app.displayName) what is playing")
            if snapshot != nil { snapshot = nil }
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
        } else {
            EventLog.shared.note("LyricBar switched on")
            if started, activity == nil {
                activity = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiatedAllowingIdleSystemSleep,
                    reason: "Following the music app so lyrics stay in time"
                )
            }
            if started { poll() }
        }
    }
    func setSnapshotForTesting(_ value: PlaybackSnapshot?) { snapshot = value }

    private func poll() {
        if pollingPausedForTesting { return }
        if suspended { return }
        evaluateFollow()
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

        // A request that has been out for far longer than its own time limit will not come back
        // on its own; without this, one lost answer would stop every later poll.
        if inFlight, ProcessInfo.processInfo.systemUptime - requestStartedAt > 8 {
            EventLog.shared.note("\(app.displayName) has not answered in 8 s; asking again")
            inFlight = false
        }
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
        var outdated = max(lastNotificationAt ?? 0, lastSeekAt) > requestStartedAt
        // A player that announces changes more often than it answers would have every answer set
        // aside and never be read; after one answer set aside, the next is taken.
        if outdated {
            if consecutiveOutdated >= 1 { outdated = false; consecutiveOutdated = 0 } else { consecutiveOutdated += 1 }
        } else {
            consecutiveOutdated = 0
        }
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
            let trackID = app == .appleMusic ? "applemusic:" + raw.trackID : raw.trackID
            var artworkURL = raw.artwork.isEmpty ? nil : URL(string: raw.artwork)
            if app == .appleMusic {
                if let file = musicArtwork[trackID], FileManager.default.fileExists(atPath: file.path) {
                    artworkURL = file
                } else {
                    loadMusicArtwork(for: trackID, key: raw.trackID)
                }
            }
            let position = Double(raw.positionMs) / 1000
            if positionGuard.isFrozen(trackID: trackID, position: position, at: raw.sampledAt,
                                      playing: raw.state == "playing", wasPlaying: snapshot?.isPlaying == true) {
                if !positionFrozen {
                    positionFrozen = true
                    EventLog.shared.note("\(app.displayName) keeps reporting position \(String(format: "%.1f", position)) s while playing; counting on from the last read that moved")
                }
                frozenReads += 1
                return
            }
            if positionFrozen {
                positionFrozen = false
                EventLog.shared.note("\(app.displayName) reports a moving position again")
            }
            if let previous = snapshot, previous.trackID == trackID, previous.isPlaying, raw.state == "playing" {
                let error = position - previous.position(at: raw.sampledAt)
                if abs(error) < 3 {     // bigger than that is a seek, not the player's own noise
                    positionErrors.append(error)
                    if positionErrors.count > 60 { positionErrors.removeFirst() }
                }
            }
            snapshot = PlaybackSnapshot(
                trackID: trackID,
                title: raw.title,
                artist: raw.artist,
                album: raw.album,
                // Reported in milliseconds; anything under 1000 can only be seconds.
                duration: raw.durationMs >= 1000 ? Double(raw.durationMs) / 1000 : Double(raw.durationMs),
                artworkURL: artworkURL,
                isPlaying: raw.state == "playing",
                position: position,
                sampledAt: raw.sampledAt
            )
        }
    }

    /// Asks the Music app for this song's artwork, off the main thread, and points the current
    /// snapshot at the saved file when it arrives (if the song is still the same).
    private func loadMusicArtwork(for id: String, key: String) {
        guard !musicArtworkBusy, musicArtworkAttempts[id, default: 0] < 3 else { return }
        musicArtworkAttempts[id, default: 0] += 1
        musicArtworkBusy = true
        scriptQueue.async { [weak self] in
            var file: URL?
            if let found = readMusicArtwork(), found.id == key {
                file = saveMusicArtwork(found.data, key: found.id)
            }
            let saved = file
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.musicArtworkBusy = false
                guard self.app == .appleMusic, let saved else { return }
                self.musicArtwork[id] = saved
                if self.snapshot?.trackID == id { self.snapshot?.artworkURL = saved }
            }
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
        out.append("Position reads: \(positionFrozen ? "FROZEN, the player keeps repeating one position" : "moving"); repeated reads ignored so far: \(frozenReads)")
        if positionErrors.count >= 5 {
            let mean = positionErrors.reduce(0, +) / Double(positionErrors.count)
            let spread = positionErrors.map { abs($0) }.max() ?? 0
            out.append(String(format: "Position reads vs the clock over the last %d reads: on average %+.0f ms (negative = the player's answer is behind), worst %.0f ms",
                              positionErrors.count, mean * 1000, spread * 1000))
        }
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
        positionGuard.reset()
        positionFrozen = false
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
