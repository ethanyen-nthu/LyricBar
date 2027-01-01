// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import Combine
import LyricBarCore
import Network

/// Ties everything together: watches Spotify, fetches lyrics, and works out
/// which line is current. The overlay and menu bar only read from this.
/// The settings that reach the browser.
private struct BrowserSettings: Equatable {
    var on, captions, aligning, web: Bool
    var sites: String
    var songsOnly, auto: Bool
}

@MainActor
final class LyricsController: ObservableObject {
    enum Status: Equatable {
        case idle
        case loading
        case synced
        case estimated
        case instrumental
        case notFound
        /// Words exist for this song, but without timing and "unsynced lyrics" is off.
        case untimed
        case error(String)
    }

    @Published private(set) var status: Status = .idle {
        didSet { statusChanged() }
    }
    @Published private(set) var lines: [LyricLine] = [] {
        didSet {
            itemsKey = nil
            paceTicking()
        }
    }
    /// The lines as the lyrics source timed them, before this song's own stretch (if any).
    private var rawLines: [LyricLine] = []
    @Published private(set) var currentIndex: Int?
    /// The lines in the order they are shown, with a ♪ where the music plays on its own, and the
    /// one being shown now. The top bar and the lock screen follow these, so the ♪ is the "next
    /// line" before it comes instead of an empty place.
    @Published private(set) var items: [LyricItem] = []
    @Published private(set) var itemIndex: Int?
    @Published private(set) var snapshot: PlaybackSnapshot? {
        didSet { paceTicking() }
    }
    @Published private(set) var artwork: NSImage?
    /// Translated lines of the current song by line number, once translation is switched on
    /// and the translations have been made.
    @Published private(set) var translations: [Int: String] = [:]
    @Published private(set) var translationState: LyricTranslationState = .off
    @Published private(set) var demoMode = false
    /// For the self-test: the sample song then shows only where a real one would.
    var sampleKeepsToSettings = false
    @Published private(set) var toast: String?
    /// True after "Resync" until a line is clicked: that line is the one being sung right now.
    @Published private(set) var resyncPicking = false
    @Published private(set) var access: PlayerAccess = .unknown
    @Published private(set) var playerRunning = false
    /// The music app being followed.
    @Published private(set) var musicApp: MusicApp = .spotify
    /// The other music app, while it is open and playing.
    @Published private(set) var otherPlayingApp: MusicApp?
    /// True while LyricBar has permission but the music app's answers keep failing.
    @Published private(set) var playerReadFailed = false
    /// True while the top bar is the one showing the lyrics.
    @Published private(set) var topBarActive = false
    /// True once a lookup has been running long enough that "Loading lyrics…" is worth
    /// showing even where an empty window would normally stay hidden.
    @Published private(set) var loadingIsSlow = false
    /// True while one of the apps the person chose to keep the lyrics out of is in front.
    @Published private(set) var frontAppHidden = false

    let monitor: PlayerMonitor
    /// A YouTube tab in the browser, a second source next to the music app. A testing option.
    let browser = BrowserVideoMonitor()
    let store: PreferencesStore
    let provider = LyricsProvider()
    /// Makes `translations`, when lyric translation is switched on.
    private(set) var translator: LyricTranslator?

    private let cache = LyricsCache()
    private var loadedTrackID: String?
    private(set) var currentRecord: LRCLIBRecord?
    private var fetchTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var artworkURL: URL?
    private var artworkWanted = false
    private var lastLoadAttempt: TimeInterval = 0
    /// Failed lookups of the current song in a row, for how long to wait before the next try.
    private var lookupFailures = 0
    private var slowLoadTask: Task<Void, Never>?
    private var resumeTask: Task<Void, Never>?
    private let pathMonitor = NWPathMonitor()
    /// What the last lookup tried, for "Copy Diagnostics".
    private(set) var lookupTrace: [String] = []
    private var tickTimer: Timer?
    /// When the line on screen last changed, and the line a "stuck" note was already written for.
    private var lastIndexChangeAt: TimeInterval = 0
    private var stuckReportedFor: Int?
    private var cancellables = Set<AnyCancellable>()

    /// Until this time (system uptime) the window stays up even with nothing to
    /// show, so a message like "Press play in Spotify" is seen rather than the
    /// window silently staying hidden.
    private var noticeUntil: TimeInterval = 0
    private var noticeExpiryPending = false

    init(monitor: PlayerMonitor, store: PreferencesStore, songTimings: SongTimingStore? = nil) {
        self.monitor = monitor
        self.store = store
        self.songTimings = songTimings ?? SongTimingStore(file: SongTimingStore.standardFile())
    }

    /// Songs saved without timing are looked up again after this long.
    static let untimedRecheckInterval: TimeInterval = 7 * 24 * 3600

    /// A song that came up empty is not looked up again for this long (Reload skips the wait).
    static let missRetryInterval: TimeInterval = 24 * 3600

    func setTranslations(_ value: [Int: String], state: LyricTranslationState) {
        if translations != value { translations = value }
        if translationState != state { translationState = state }
    }

    func start() {
        translator = LyricTranslator(controller: self, store: store)
        translator?.start()
        // Say something for the first moments after launch, even if nothing is playing.
        showNotice(for: 25)

        // Earlier versions kept the first untimed copy of a song forever, even when a
        // timed one exists. Look those songs up again, once.
        let purgeKey = "LyricBar.purgedUntimedLyrics.1"
        if !UserDefaults.standard.bool(forKey: purgeKey) {
            cache.removeUnsynced()
            UserDefaults.standard.set(true, forKey: purgeKey)
        }

        browser.musicIsPlaying = { [weak self] in self?.monitor.snapshot?.isPlaying == true }
        // A long video that names its songs without times: where each starts is worked out from their lengths.
        let source = provider.client
        browser.songEstimator = { names, title, duration in
            await UntimedSongList.estimate(names: names, videoTitle: title, duration: duration, source: source)
        }
        browser.listSettler = { reading, title, channel in
            await SongListReader.settle(reading, videoTitle: title, channel: channel, source: source)
        }
        // The master switch: off, nothing is chosen, so nothing is shown and no lyrics are looked up.
        let switchedOn = store.$prefs.map(\.appEnabled).removeDuplicates()
        Publishers.CombineLatest3(monitor.$snapshot, browser.$snapshot, switchedOn)
            .sink { [weak self] music, web, on in
                guard let self else { return }
                self.handleMonitorSnapshot(on ? self.choose(music: music, web: web) : nil)
            }
            .store(in: &cancellables)
        switchedOn
            .sink { [weak self] on in
                self?.monitor.setSuspended(!on)
                if !on { self?.setDemo(false) }
            }
            .store(in: &cancellables)
        store.$prefs
            .map(\.youTubeReadComments)
            .removeDuplicates()
            .sink { BrowserVideoScript.readComments = $0 }
            .store(in: &cancellables)
        store.$prefs
            .map { SpeedSetting(rate: $0.browserSpeedOn ? $0.browserSpeed : 1, pitch: $0.browserSpeedPitch) }
            .removeDuplicates()
            .sink { [weak self] in
                BrowserVideoScript.speed = $0.rate
                BrowserVideoScript.speedFollowsPitch = $0.pitch
                // The tab is told now, not at the next look.
                self?.browser.refreshNow()
            }
            .store(in: &cancellables)
        // A speed picked in the player's own menu becomes LyricBar's, instead of being put back a moment later.
        browser.onSpeedChosen = { [weak self] chosen in
            guard let self, self.store.prefs.browserSpeedOn else { return }
            let rounded = min(max((chosen * 20).rounded() / 20, 0.5), 2)
            guard abs(rounded - self.store.prefs.browserSpeed) > 0.001 else { return }
            EventLog.shared.note(String(format: "video speed: %.2f\u{00D7}, as chosen in the player", rounded))
            self.store.prefs.browserSpeed = rounded
        }
        store.$prefs
            .map { BrowserSettings(on: $0.youTubeEnabled && $0.appEnabled, captions: $0.youTubeCaptions, aligning: $0.youTubeAlign, web: $0.webPlayersEnabled, sites: $0.webPlayerSites, songsOnly: $0.youTubeSongsOnly, auto: $0.youTubeAutoLyrics) }
            .removeDuplicates()
            .sink { [weak self] now in
                self?.browser.configure(enabled: now.on, captions: now.captions, aligning: now.aligning, webPlayers: now.web,
                                        extraSites: WebPlayerSites.extraHosts(from: now.sites), songsOnly: now.songsOnly, autoLyrics: now.auto)
            }
            .store(in: &cancellables)
        store.$prefs
            .map(\.listenToAlign)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] on in
                guard let self else { return }
                if on {
                    if let id = self.loadedTrackID { self.startListening(for: id) }
                } else {
                    self.stopListening()
                }
            }
            .store(in: &cancellables)
        monitor.$access.assign(to: &$access)
        monitor.$playerRunning.assign(to: &$playerRunning)
        monitor.$app.assign(to: &$musicApp)
        monitor.$otherPlayingApp.assign(to: &$otherPlayingApp)
        monitor.$lastError.map { $0 != nil }.removeDuplicates().assign(to: &$playerReadFailed)

        store.$prefs
            .map { $0.showAlbumArt || $0.shows(.island) }
            .removeDuplicates()
            .sink { [weak self] _ in
                // Run after the property has actually changed.
                Task { [weak self] in self?.refreshArtwork() }
            }
            .store(in: &cancellables)

        // A lookup that failed because the network was down is tried again the moment it is back.
        pathMonitor.pathUpdateHandler = { @Sendable [weak self] path in
            let up = path.status == .satisfied
            Task { @MainActor [weak self] in self?.networkChanged(up: up) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "app.lyricbar.network"))

        paceTicking()
        monitor.start()
    }

    /// Lyrics are followed twenty times a second, but only while they move. Paused, or with nothing to follow, looking
    /// twice a second is plenty and lets the Mac rest. Anything new is looked at right away.
    private func paceTicking() {
        let wanted: TimeInterval = snapshot?.isPlaying == true && !lines.isEmpty ? 0.05 : 0.5
        if let timer = tickTimer, timer.timeInterval == wanted {
            if wanted > 0.05 { timer.fireDate = Date(timeIntervalSinceNow: 0.02) }
            return
        }
        tickTimer?.invalidate()
        let timer = Timer(timeInterval: wanted, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = wanted / 5
        RunLoop.main.add(timer, forMode: .common)
        timer.fireDate = Date(timeIntervalSinceNow: 0.02)
        tickTimer = timer
    }

    // MARK: Sources

    /// What is playing: the music app, or a video in the browser. Whatever plays wins.
    private func choose(music: PlaybackSnapshot?, web: PlaybackSnapshot?) -> PlaybackSnapshot? {
        let pick = PlaybackSourcePick.pick(musicPlaying: music?.isPlaying, browserPlaying: web?.isPlaying, lastPlayed: lastPlayedSource)
        if music?.isPlaying == true || web?.isPlaying == true { lastPlayedSource = pick }
        switch pick {
        case .music: return music
        case .browser: return web
        case .none: return nil
        }
    }

    /// Which source played last, so that with both paused the one just heard stays up.
    private var lastPlayedSource: PlaybackSourcePick?

    private func chosenSnapshot() -> PlaybackSnapshot? {
        store.prefs.appEnabled ? choose(music: monitor.snapshot, web: browser.snapshot) : nil
    }

    // MARK: Derived state

    var currentText: String? {
        guard let i = itemIndex, items.indices.contains(i) else { return nil }
        return text(of: items[i])
    }

    /// The line after the current one. Before the first line, that is the first line. A stretch
    /// of music with no words shows as ♪, so the place is not left empty.
    var nextText: String? {
        let next = (itemIndex ?? -1) + 1
        guard items.indices.contains(next) else { return nil }
        return text(of: items[next])
    }

    /// What an entry says: its words, "♪" for music, or nothing when notes are switched off.
    func text(of item: LyricItem) -> String? {
        if item.isNote { return store.prefs.showNoteForGaps ? "♪" : nil }
        return item.text
    }

    /// True while a ♪ that no blank line stands for is shown: the music is playing on its own
    /// after a line that the lyrics keep as the current one.
    var inWorkedOutNote: Bool {
        guard let i = itemIndex, items.indices.contains(i) else { return false }
        return items[i].isNote && items[i].line == nil
    }

    /// Two lines that each keep their own side, for the top bar's "keep lines in place"
    /// mode. Nil while there are no lyrics to pair up.
    var linePair: LinePair? {
        guard hasLyrics else { return nil }
        return LinePair.make(texts: lines.map(\.text), current: currentIndex, notes: store.prefs.showNoteForGaps)
    }

    /// What the top bar needs to show the current line word by word: nil unless the lyrics have
    /// real timing and the line has words. Unsynced and estimated lyrics are spread evenly, so
    /// a word being "sung" would only be a guess.
    func topBarProgress() -> TopBarProgress? {
        guard status == .synced, let at = itemIndex, items.indices.contains(at), !items[at].isNote,
              let index = items[at].line, lines.indices.contains(index),
              !lines[index].text.isEmpty, let snap = snapshot else { return nil }
        let lines = self.lines
        let offset = effectiveOffset(for: snap.trackID)
        let lineTime = lines[index].time
        let clock = LineClock(index: index, in: lines)
        let position = { snap.position(at: ProcessInfo.processInfo.systemUptime) - offset }
        // A word lights a hair before it is sung: the bar takes a moment to draw, and a word
        // that lights late looks like the whole line is late.
        let drawLead = 0.12
        return TopBarProgress(
            isPlaying: snap.isPlaying,
            lineNumber: index + 1,
            fraction: { clock?.fraction(at: position() + drawLead) ?? 0 },
            secondsIn: { position() - lineTime }
        )
    }

    /// What the island shows: the line being sung and the next one; before the first line, and without lyrics, the song itself.
    var islandPieces: [IslandPiece] {
        let title = IslandPiece(id: -1, text: snapshot?.title ?? placeholder ?? "", isLeft: true, isNow: true, isTitle: snapshot != nil)
        guard hasLyrics else {
            return [title] + (snapshot.map { [IslandPiece(id: -2, text: $0.artist, isLeft: false, isNow: false, isTitle: true)] } ?? [])
        }
        return IslandPiece.around(itemIndex ?? -1, texts: items.map { text(of: $0) ?? "" }, isNote: { items[$0].isNote }, title: title,
                                  takesTurns: store.prefs.topBarAlternate)
    }

    /// The line that takes the most room; a Chinese, Japanese or Korean character is as wide as two letters.
    var longestLine: String {
        if longest.of != lines {
            func width(_ line: LyricLine) -> Int {
                var sum = 0
                for c in line.text.unicodeScalars { sum += c.value > 0x2E7F ? 2 : 1 }
                return sum
            }
            longest = (lines, lines.max { width($0) < width($1) }?.text ?? "")
        }
        return longest.line
    }
    private var longest: (of: [LyricLine], line: String) = ([], "")

    /// The time left until the next line, while a ♪ is shown.
    func islandWait() -> IslandWait? {
        guard status == .synced, let snap = snapshot, let next = items.indices.first(where: { $0 > (itemIndex ?? -1) && !items[$0].isNote }) else { return nil }
        let from: TimeInterval
        if let at = itemIndex, items.indices.contains(at) {
            guard items[at].isNote else { return nil }
            from = items[at].time
        } else { from = 0 }
        let whole = items[next].time - from, end = items[next].time, offset = effectiveOffset(for: snap.trackID)
        guard whole > 2 else { return nil }
        return IslandWait(isPlaying: snap.isPlaying) { min(max((end - snap.position(at: ProcessInfo.processInfo.systemUptime) + offset) / whole, 0), 1) }
    }

    func setTopBarActive(_ active: Bool) {
        if topBarActive != active { topBarActive = active }
    }

    func setFrontAppHidden(_ hidden: Bool) {
        guard frontAppHidden != hidden else { return }
        frontAppHidden = hidden
        EventLog.shared.note(hidden ? "lyrics hidden: an app on the hide list is in front" : "lyrics back: the app in front is not on the hide list")
    }

    /// Jumps the song to the start of a line, for a click on it. Only for lyrics with real
    /// timing: unsynced ones are spread evenly, so a line says nothing about where it is sung.
    func seekToLine(_ index: Int) {
        guard !demoMode, status == .synced, lines.indices.contains(index), let snap = snapshot else { return }
        // After "Resync", the next click on a line says "this is what I hear", not "go there".
        if resyncPicking {
            alignLine(index)
            return
        }
        let target = max(0, lines[index].time + effectiveOffset(for: snap.trackID) + 0.02)
        if snap.trackID.hasPrefix("youtube:") || snap.trackID.hasPrefix("ytchapter:") || snap.trackID.hasPrefix("web:") { browser.seek(to: target) } else { monitor.seek(to: target) }
    }

    // MARK: Play, pause, next, back

    /// True while there is a song to press play, pause, next or back for.
    var canControlPlayback: Bool { !demoMode && snapshot != nil }

    /// Next and back work for the music apps and YouTube; another music site's page has no button LyricBar can press.
    var canSkip: Bool { canControlPlayback && snapshot?.trackID.hasPrefix("web:") != true }

    private var followsBrowserVideo: Bool {
        guard let id = snapshot?.trackID else { return false }
        return id.hasPrefix("youtube:") || id.hasPrefix("ytchapter:") || id.hasPrefix("web:")
    }

    func togglePlayPause() {
        guard canControlPlayback else { return }
        if followsBrowserVideo { browser.togglePlayPause() } else { monitor.togglePlayPause() }
    }

    func skip(forward: Bool) {
        guard canSkip else { return }
        if followsBrowserVideo { browser.skip(forward: forward) } else { monitor.skip(forward: forward) }
    }

    /// Jumps the song to a place along its bar, from 0 to 1.
    func seek(toFraction fraction: Double) {
        guard canControlPlayback, let snap = snapshot, snap.duration > 0 else { return }
        let target = PlaybackClock.time(atFraction: fraction, duration: snap.duration)
        if followsBrowserVideo { browser.seek(to: target) } else { monitor.seek(to: target) }
    }

    /// Lets the menu bar panel ask for the cover while it is open, apart from the full-screen and lock-screen views.
    func setPanelWantsArtwork(_ wanted: Bool) {
        guard wanted != panelWantsArtwork else { return }
        panelWantsArtwork = wanted
        refreshArtwork()
    }
    private var panelWantsArtwork = false

    /// Lets the Current song page ask for the cover while it is showing.
    func setSongPageWantsArtwork(_ wanted: Bool) {
        guard wanted != songPageWantsArtwork else { return }
        songPageWantsArtwork = wanted
        refreshArtwork()
    }
    private var songPageWantsArtwork = false

    /// The followed app's name, for the sentences that mention it.
    var playerName: String { musicApp.displayName }

    /// True while macOS hasn't (yet) let LyricBar control the music app.
    var accessMissing: Bool { access.isMissing }

    /// What to tell the person when nothing is playing, or LyricBar can't see the music app.
    var setupHint: String? {
        let name = playerName
        if snapshot == nil, let other = otherPlayingApp {
            return String(format: tr("%@ is playing. Click the menu bar icon to follow it."), other.displayName)
        }
        if !playerRunning { return String(format: tr("Open %@ to see lyrics here"), name) }
        switch access {
        case .denied: return String(format: tr("Allow LyricBar to control %@: System Settings, Privacy & Security, Automation"), name)
        case .waiting: return String(format: tr("Click OK on the macOS prompt to let LyricBar read %@"), name)
        case .notAsked: return String(format: tr("LyricBar needs your OK to read %@. Click the menu bar icon, then Allow Access."), name)
        case .unknown, .granted: break
        }
        if snapshot == nil { return String(format: tr("Press play in %@"), name) }
        return nil
    }

    /// Why no lyrics are on screen even though a song is playing, when a setting or the
    /// app in front is the reason. For the menu, so a hidden window never looks like a bug.
    func hiddenReason(prefs: Preferences) -> String? {
        guard snapshot != nil, !demoMode else { return nil }
        // While a notice such as "No lyrics found" is still up, the window is not hidden yet.
        let noticeActive = ProcessInfo.processInfo.systemUptime < noticeUntil
        if frontAppHidden { return tr("Hidden while an app on your hide list is in front") }
        if prefs.hideWhenPaused && snapshot?.isPlaying == false { return tr("Hidden while paused (Settings → General)") }
        if prefs.hideWhenNoLyrics && !hasLyrics && !noticeActive && status != .loading && status != .idle {
            return tr("The lyrics window stays hidden for songs without lyrics (Settings → General)")
        }
        if waitsForFullScreen(prefs: prefs) {
            return tr("The top bar only appears in full-screen apps (Settings → Top bar)")
        }
        return nil
    }

    /// There are lyrics, but the only place they may show is a top bar that waits for the menu bar to hide.
    func waitsForFullScreen(prefs: Preferences) -> Bool {
        prefs.showTopBar && prefs.topBarOnlyWhenMenuBarHidden && !prefs.showOverlay && !topBarActive && hasLyrics
    }

    /// Text to show instead of lyrics when there are none to show.
    var placeholder: String? {
        if snapshot == nil, let hint = setupHint { return hint }
        switch status {
        case .loading: return tr("Loading lyrics…")
        case .instrumental: return tr("♪ Instrumental")
        case .notFound: return isHearingOut ? tr("No lyrics found yet, listening to the song…") : tr("No lyrics found")
        case .untimed: return tr("Lyrics found, but not timed")
        case .error: return tr("Couldn't load lyrics")
        case .idle: return snapshot == nil ? nil : "♪"
        case .synced, .estimated: return nil
        }
    }

    var statusText: String { describeStatus(tr) }

    /// The status in words. Diagnostics pass an identity function so they stay in English.
    private func describeStatus(_ t: (String) -> String) -> String {
        switch status {
        case .idle: return snapshot == nil ? t("Nothing playing") : t("No lyrics for this item")
        case .loading: return t("Loading…")
        case .synced: return t("Synced lyrics")
        case .estimated: return t("Unsynced lyrics (approximate timing)")
        case .instrumental: return t("Instrumental")
        case .notFound: return isHearingOut ? t("No lyrics found yet, listening to the song…") : t("No lyrics found")
        case .untimed: return t("Only lyrics without times exist")
        case .error(let message): return String(format: t("Error: %@"), message)
        }
    }

    var hasLyrics: Bool { status == .synced || status == .estimated }

    func shouldShowOverlay(prefs: Preferences) -> Bool {
        guard prefs.appEnabled else { return false }
        // One set of lyrics at a time: the top bar takes over while it is showing.
        if prefs.showTopBar && prefs.hideFloatingBehindTopBar && topBarActive { return false }
        if demoMode, !sampleKeepsToSettings { return true }
        guard prefs.showOverlay else { return false }
        return hasSomethingToShow(prefs: prefs)
    }

    /// Whether lyrics (or a hint about why there are none) are worth putting on screen
    /// right now, whichever window shows them.
    func hasSomethingToShow(prefs: Preferences) -> Bool {
        guard prefs.appEnabled else { return false }
        if frontAppHidden { return false }
        let noticeActive = ProcessInfo.processInfo.systemUptime < noticeUntil
        guard let snap = snapshot else {
            // Keep the window up while access to the music app is missing, and briefly at launch.
            return (accessMissing && playerRunning) || noticeActive
        }
        if prefs.hideWhenPaused && !snap.isPlaying { return false }
        if prefs.hideWhenNoLyrics && !hasLyrics { return noticeActive || (status == .loading && loadingIsSlow) }
        return true
    }

    private func showNotice(for seconds: TimeInterval) {
        noticeUntil = max(noticeUntil, ProcessInfo.processInfo.systemUptime + seconds)
        noticeExpiryPending = true
    }

    /// "No lyrics found" and friends stay on screen for a few seconds, then the
    /// window hides again if that's what the settings say.
    private func statusChanged() {
        if status != .loading {
            slowLoadTask?.cancel()
            if loadingIsSlow { loadingIsSlow = false }
        }
        switch status {
        case .notFound, .untimed, .error, .instrumental: showNotice(for: 6)
        default: break
        }
    }

    /// A plain-text summary people can paste into a bug report.
    func diagnosticLines() -> [String] {
        var out: [String] = []
        out.append("Music app: \(playerName)")
        out.append("\(playerName) running: \(playerRunning ? "yes" : "no")")
        let accessText: String
        switch access {
        case .unknown: accessText = "not checked yet"
        case .granted: accessText = "allowed"
        case .notAsked: accessText = "NOT ASKED YET (macOS hasn't been asked)"
        case .waiting: accessText = "WAITING for the macOS prompt to be answered"
        case .denied: accessText = "DENIED"
        }
        out.append("Access to \(playerName): \(accessText)")
        out.append("Permission check: \(monitor.lastAccessStatus.map { "returned \($0)" } ?? "no answer yet")")
        out.append("Last \(playerName) error: \(monitor.lastError ?? "none")")
        out.append(contentsOf: monitor.diagnosticLines())
        out.append(contentsOf: browser.diagnosticLines())
        if let s = snapshot {
            out.append("Playing: \(s.title) by \(s.artist) [\(s.trackID)], \(s.isPlaying ? "playing" : "paused"), \(Int(s.duration)) s")
        } else {
            out.append("Playing: nothing detected")
        }
        out.append("Lyrics: \(describeStatus { $0 }), \(lines.count) lines")
        if let record = currentRecord, let first = lines.first, let last = lines.last {
            let source = LyricSourceName.name(forRecordID: record.id)
            let theirs = record.duration.map { String(format: "%.0f s", $0) } ?? "unknown length"
            let ours = snapshot.map { String(format: "%.0f s", $0.duration) } ?? "?"
            out.append("Lyrics copy: \(source), timed against \(theirs); the song playing is \(ours); \(WordTimingUpgrade.hasWords(record) ? "with the time of every word" : "timed by line only")")
            out.append(String(format: "Lyrics span: first line at %.1f s, last line at %.1f s", first.time, last.time))
        }
        if let snap = snapshot, !lines.isEmpty {
            let now = ProcessInfo.processInfo.systemUptime
            let offset = effectiveOffset(for: snap.trackID)
            let position = snap.position(at: now) - offset
            if let stretch = store.prefs.trackScales[snap.trackID] {
                out.append(String(format: "Lyric stretch: this song's lyrics are stretched by %.4f (set by two resync clicks)", stretch))
            }
            out.append(String(format: "Lyric clock: player at %.1f s, lines run %+.2f s ahead of it (the lead plus your offsets), so they follow %.1f s; showing line %@ of %ld",
                              snap.position(at: now), -offset, position, currentIndex.map { String($0 + 1) } ?? "none", lines.count))
        }
        if let id = snapshot?.trackID {
            out.append("Listening to the music to line the lyrics up: \(store.prefs.listenToAlign ? (listenNotes[id] ?? "not started yet") : "off in Settings")")
            out.append("Small networks for hearing words: \(WordModel.shared() == nil ? "MISSING from this copy of the app" : "in the app")\(WordModel.lexicon == nil ? ", pronunciations missing" : "")")
            out.append("Large network for hearing words: \(store.prefs.getSpeechModel ? SpeechModelStore.shared.note : "off, as it is unless somebody turns it on")")
            if let note = singingNotes[id] { out.append("Following the singing: \(note)") }
            if let note = wordNotes[id] { out.append("Hearing the words: \(note)") }
            if let timing = songTimings[id] {
                out.append(String(format: "Remembered timing: %+.2f s, %@, %ld single lines (%.0f%% sure); %ld songs remembered", timing.shift,
                                  timing.part.map { String(format: "%+.2f s more from line %ld", $0.later, $0.resume + 1) } ?? "no break", timing.moves.count, timing.sureness * 100, songTimings.count))
                out.append("Words heard in the song: \(timing.words?.count ?? 0) of \(plainLines.count) lines")
            }
        }
        if let id = snapshot?.trackID, id.hasPrefix("youtube:") {
            out.append("Lyrics alignment with the video: \(store.prefs.youTubeAlign ? (alignNotes[id] ?? "not checked yet") : "off in Settings")")
            if let guess = studioGuesses[id] {
                out.append(guess.speed > 0 ? Self.speedLine(guess.studioLength, guess.speed)
                    : "Video timing: the lyrics follow the studio recording (\(guess.studioLength > 0 ? "\(Int(guess.studioLength)) s" : "length unknown")); this video is \(snapshot.map { "\(Int($0.duration)) s" } ?? "?"), so the timing is a guess")
            }
            if let seconds = introSuggestion {
                out.append("Video intro: the lyrics end \(seconds) s before the video does, so LyricBar suggests starting them \(seconds) s later (not applied unless you press it)")
            }
        } else if let id = snapshot?.trackID, let guess = studioGuesses[id], guess.speed > 0 {
            out.append(Self.speedLine(guess.studioLength, guess.speed))
        }
        if let id = snapshot?.trackID, let note = readOutNotes[id] { out.append("Automatic captions because no lyrics were found: \(note)") }
        if let id = snapshot?.trackID, let note = hearOutNotes[id] { out.append("Listening because no lyrics were found: \(note)\(hearOutSpeech[id].map { "; speech recognition: " + $0 } ?? "")") }
        if !lookupTrace.isEmpty {
            out.append("Lyrics lookup for this song:")
            out.append(contentsOf: lookupTrace.prefix(40).map { "  " + $0 })
        }
        out.append("Demo mode: \(demoMode ? "on" : "off")")
        if !store.prefs.appEnabled { out.append("LyricBar master switch: OFF (nothing is shown, read or looked up)") }
        out.append(contentsOf: EventLog.shared.diagnosticLines())
        return out
    }

    // MARK: Playback updates

    private func handleMonitorSnapshot(_ s: PlaybackSnapshot?) {
        guard !demoMode else { return }
        // The player is asked every second, and every new answer has all windows drawn anew.
        if let s, let snapshot, s.onlyRepeats(snapshot) {} else { snapshot = s }
        guard let s else {
            resetLyrics()
            return
        }
        if s.trackID != loadedTrackID {
            lookupFailures = 0
            EventLog.shared.note("new song: \(s.title) (\(s.isPlaying ? "playing" : "paused"))")
            loadLyrics(for: s)
        } else if case .error = status,
                  ProcessInfo.processInfo.systemUptime - lastLoadAttempt > RetryPolicy.delay(afterFailures: lookupFailures - 1) {
            EventLog.shared.note("looking for the lyrics again after a failed lookup")
            loadLyrics(for: s)
        }
        refreshArtwork()
    }

    /// The network is reachable. A lookup that failed is repeated at once. One that is still
    /// running may be stuck on a connection that was lost while the Mac slept or switched
    /// networks, so after a few seconds it is started again on the working one.
    private func networkChanged(up: Bool) {
        let wasDown = networkDown
        networkDown = !up
        // macOS also reports a network that was there all along (AirDrop, a VPN, another access point). A lookup that is
        // getting on is not started over for that.
        guard up, !demoMode, let snap = snapshot else { return }
        let age = ProcessInfo.processInfo.systemUptime - lastLoadAttempt
        switch status {
        case .error:
            EventLog.shared.note("network is back; looking for the lyrics again")
        case .loading where wasDown && age > 3:
            EventLog.shared.note("network is back while the lookup was waiting (\(Int(age)) s); starting it again")
        default:
            return
        }
        lookupFailures = 0
        loadLyrics(for: snap)
    }

    /// The Mac woke up, the screen was unlocked or the session came back. Right then the
    /// network is usually not back yet and Spotify may need a moment, so a lookup that began
    /// (or failed) around the wake-up would otherwise sit for tens of seconds. Look again
    /// a few times in the next seconds.
    func systemResumed(_ reason: String) {
        EventLog.shared.note("System back: \(reason)")
        monitor.refreshNow()
        resumeTask?.cancel()
        resumeTask = Task { [weak self] in
            for wait in [1.5, 3.0, 5.5] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.recheckAfterResume()
            }
        }
    }

    private func recheckAfterResume() {
        monitor.refreshNow()
        guard !demoMode, let snap = snapshot else { return }
        let age = ProcessInfo.processInfo.systemUptime - lastLoadAttempt
        switch status {
        case .error:
            EventLog.shared.note("lyrics had failed before the wake-up; looking again")
        case .loading where age > 6:
            EventLog.shared.note("lyrics lookup was stuck for \(Int(age)) s across the wake-up; starting it again")
        default:
            return
        }
        lookupFailures = 0
        loadLyrics(for: snap)
    }

    private var networkDown = false

    private func resetLyrics() {
        fetchTask?.cancel()
        slowLoadTask?.cancel()
        loadedTrackID = nil
        currentRecord = nil
        lines = []
        currentIndex = nil
        clearItems()
        status = .idle
        artwork = nil
        artworkURL = nil
    }

    private func loadLyrics(for snap: PlaybackSnapshot) {
        fetchTask?.cancel()
        hearOutTask?.cancel()
        readOutTask?.cancel()
        autoLyrics.remove(snap.trackID)
        hearingOutTrack = nil
        loadedTrackID = snap.trackID
        currentRecord = nil
        lines = []
        currentIndex = nil
        clearItems()
        artwork = nil
        artworkURL = nil
        lastLoadAttempt = ProcessInfo.processInfo.systemUptime
        lookupTrace = []        // never leave the previous song's lookup in the report
        slowLoadTask?.cancel()
        loadingIsSlow = false   // a new song starts its own clock

        // Ads and podcast episodes have no lyrics.
        guard snap.trackID.hasPrefix("spotify:track:") || snap.trackID.hasPrefix("spotify:local:")
                || snap.trackID.hasPrefix("applemusic:") || snap.trackID.hasPrefix("youtube:") || snap.trackID.hasPrefix("ytchapter:") || snap.trackID.hasPrefix("web:") else {
            status = .idle
            return
        }

        status = .loading
        // A lookup over the network can take several seconds. After a moment, say so even
        // where an empty window would stay hidden, so "nothing happens" never looks like a bug.
        let loadingID = snap.trackID
        slowLoadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled, let self, self.status == .loading, self.loadedTrackID == loadingID else { return }
            self.loadingIsSlow = true
        }
        let id = snap.trackID
        let spotifyID = id.hasPrefix("spotify:track:") ? String(id.dropFirst("spotify:track:".count)) : ""
        let query = TrackQuery(title: snap.title, artist: snap.artist, album: snap.album, duration: snap.duration, spotifyID: spotifyID)
        let provider = self.provider
        let cache = self.cache

        let staleAfter = Self.untimedRecheckInterval
        let missWait = Self.missRetryInterval
        // Other sources, only the ones the person turned on. AMLL goes first (every word timed by hand and
        // checked), then Kugou, which times every word too.
        var others: [any FallbackLyricsSource] = []
        let handTimed: (any FallbackLyricsSource)? = store.prefs.useAMLL ? AMLLSource() : nil
        if let handTimed {
            others.append(handTimed)
            Task { await AMLLIndexStore.shared.warmUp() }
        }
        if store.prefs.useKugou { others.append(KugouSource()) }
        if store.prefs.useBetterLyrics { others.append(BetterLyricsSource()) }
        if store.prefs.useNetEase { others.append(NetEaseSource()) }
        let extra: (any FallbackLyricsSource)? = others.isEmpty ? nil : FallbackChain(others)
        // The sources that time every word, asked in turn when LRCLIB's copy is timed by line only.
        let wordSources: [any FallbackLyricsSource] = others.filter(\.givesWordTiming)
        let words: (any FallbackLyricsSource)? = wordSources.first
        let moreWords = Array(wordSources.dropFirst())
        let names: (any SongNameSource)? = store.prefs.useAppleNames ? AppleSongNames() : nil
        let askVocaDB = store.prefs.useVocaDB
        // A recording of another length has the right words at the wrong times, which hearing the song puts right.
        var canHear = false
        if #available(macOS 14.2, *) { canHear = store.prefs.listenToAlign }
        let anyLength = canHear
        let folderPath: String? = store.prefs.lyricsFolder.isEmpty ? nil : store.prefs.lyricsFolder
        let saveToFolder = store.prefs.saveLyricsToFolder && folderPath != nil
        let canSave = id.hasPrefix("spotify:track:") || id.hasPrefix("applemusic:")
        // The lyrics saved in a song's own tags in Music are the last place to look.
        let tagID: String? = id.hasPrefix("applemusic:") ? String(id.dropFirst("applemusic:".count)) : nil
        let isYouTube = id.hasPrefix("youtube:")
        // A song on YouTube Music (it has an album) is the recording itself and is looked up like one on Spotify.
        let isVideo = isYouTube && snap.album.isEmpty
        let wantCaptions = isYouTube && store.prefs.youTubeCaptions
        let browser = self.browser
        fetchTask = Task { [weak self] in
            /// Why the video's own captions were not used, for "Copy Diagnostics".
            var captionNote: String?
            /// True when the video's own captions were lyrics and they are now showing. Captions
            /// a person wrote are timed to this very video, live or not.
            @MainActor func useCaptions() async -> Bool {
                guard wantCaptions else { return false }
                let videoID = String(id.dropFirst("youtube:".count))
                var outcome = browser.captionOutcome(for: videoID)
                var waited = 0.0
                // The page has YouTube's player fetch the captions, a second or three after the video is noticed.
                while outcome == .pending, waited < 18 {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    waited += 0.25
                    guard !Task.isCancelled, self?.loadedTrackID == id else { return true }
                    outcome = browser.captionOutcome(for: videoID)
                }
                switch outcome {
                case .ready(let lrc, let count):
                    guard let record = LyricsImport.record(fromFile: lrc, title: query.title, artist: query.artist, album: query.album, duration: query.duration) else { return false }
                    guard !Task.isCancelled, self?.loadedTrackID == id else { return true }
                    cache.save(record, key: id)
                    cache.save(record, key: Self.handPickedKey(id))
                    cache.removeMiss(key: Self.missKey(id))
                    self?.captionLyrics.insert(id)
                    self?.lookupTrace = ["used the video's own captions as the lyrics (\(count) lines)"]
                    EventLog.shared.note("lyrics: used the video's own captions (\(count) lines)")
                    self?.apply(record: record, trackID: id)
                    // The captions are showing. Word timing for the studio recording, moved onto this video
                    // by the lines the captions share with it, replaces them when it plainly lines up.
                    if !wordSources.isEmpty {
                        let moved = await provider.shiftedWordCopy(for: record, query: query, sources: wordSources, alsoAsPlaying: true)
                        guard !Task.isCancelled, self?.loadedTrackID == id else { return true }
                        self?.lookupTrace += moved.trace
                        if let better = moved.record {
                            cache.save(better, key: id)
                            cache.save(better, key: Self.handPickedKey(id))
                            EventLog.shared.note("lyrics: word timing moved onto the video's captions")
                            self?.apply(record: better, trackID: id)
                        }
                    }
                    return true
                case .unavailable(let why):
                    captionNote = "the video's own captions were not used: \(why)"
                case .pending:
                    captionNote = "the video's own captions were still downloading after 18 s"
                }
                return false
            }

            /// True when the song's own tags had lyrics and they are now showing.
            @MainActor func useSongTags() async -> Bool {
                guard let tagID, let text = await MusicControl.lyrics(persistentID: tagID),
                      let record = LyricsImport.record(fromFile: text, title: query.title, artist: query.artist, album: query.album, duration: query.duration)
                else { return false }
                guard !Task.isCancelled, self?.loadedTrackID == id else { return true }
                self?.lookupTrace.append("used the lyrics saved in the song's own tags in Music")
                EventLog.shared.note("lyrics: used the lyrics saved in the song's tags in Music (\(record.hasSynced ? "timed" : "text only"))")
                self?.apply(record: record, trackID: id)
                return true
            }

            /// Vocaloid songs, text only.
            @MainActor func useVocaDB() async -> Bool {
                guard askVocaDB, let record = await VocaDBSource().find(query, isVideo: isVideo) else { return false }
                guard !Task.isCancelled, self?.loadedTrackID == id else { return true }
                self?.lookupTrace.append("VocaDB: found the lyrics (text only)")
                EventLog.shared.note("lyrics: found on VocaDB (text only)")
                cache.save(record, key: id)
                self?.apply(record: record, trackID: id)
                return true
            }

            /// Lyrics written out under the video: text only, until the song has been heard with them.
            @MainActor func useDescription() async -> Bool {
                guard isYouTube else { return false }
                let videoID = String(id.dropFirst("youtube:".count))
                // The page is asked again a few seconds after the video starts, when it was not ready at first.
                var text = browser.descriptionText(for: videoID)
                for _ in 0..<6 where text == nil {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    guard !Task.isCancelled, self?.loadedTrackID == id else { return true }
                    text = browser.descriptionText(for: videoID)
                }
                guard let text, let lyrics = DescriptionLyrics.find(in: text, han: ChineseScript.containsHan(browser.videoText(for: videoID)?.title ?? query.title)) else { return false }
                let record = LRCLIBRecord(id: DescriptionLyrics.recordID, trackName: query.title, artistName: query.artist, albumName: nil,
                                          duration: query.duration, plainLyrics: lyrics, syncedLyrics: nil)
                self?.lookupTrace.append("used the lyrics written in the video's description (\(TextLyrics.lines(in: lyrics).count) lines, text only)")
                EventLog.shared.note("lyrics: found in the video's description (text only)")
                cache.save(record, key: id)
                self?.apply(record: record, trackID: id)
                return true
            }

            // A file in the person's own lyrics folder comes first, unless they picked a match by hand.
            if let folderPath, cache.load(key: Self.handPickedKey(id)) == nil {
                let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
                let local = await Task.detached { LyricsFolder.find(in: folder, for: query) }.value
                if let local {
                    guard !Task.isCancelled, self?.loadedTrackID == id else { return }
                    self?.lookupTrace = ["used a file from your lyrics folder (\(local.hasSynced ? "timed" : "text only"))"]
                    EventLog.shared.note("lyrics: used a file from the lyrics folder")
                    self?.apply(record: local, trackID: id)
                    return
                }
            }
            var cached = cache.load(key: id)
            // A copy saved earlier whose lines run well past its own length is not used: it was wrong when it was saved.
            if let saved = cached, saved.runsPastItsLength,
               cache.load(key: Self.studioTimedKey(id)) == nil, cache.load(key: Self.speedScaledKey(id)) == nil {
                EventLog.shared.note("lyrics: the saved copy runs \(Int(saved.overrun)) s past its own length, so it was not used")
                cache.remove(key: id)
                cached = nil
            }
            if cached == nil, isYouTube, await useCaptions() { return }
            if cached == nil, cache.isRecentMiss(key: Self.missKey(id), maxAge: missWait) {
                if await useSongTags() { return }
                if await useDescription() { return }
                guard !Task.isCancelled, self?.loadedTrackID == id else { return }
                self?.lookupTrace = ["no lyrics were found for this song recently; use Reload to look again"]
                EventLog.shared.note("lyrics: none found earlier today, not asking again")
                self?.status = .notFound
                self?.readOut(id)
                self?.hearOut(id)
                return
            }
            if let cached {
                if let flag = cache.load(key: Self.studioTimedKey(id)), isYouTube || cache.load(key: Self.speedScaledKey(id)) != nil {
                    // Saved as the studio recording's: the guess about the video is made again.
                    let studioLength = flag.duration ?? 0
                    if cache.load(key: Self.speedScaledKey(id)) != nil, studioLength >= 60, query.duration > 0 {
                        // Its times were multiplied by the speed change, not moved.
                        self?.setStudioGuess(id, estimate: nil, studioOnly: true, speed: query.duration / studioLength)
                    } else {
                        let extra = studioLength >= 60 ? query.duration - studioLength : 0
                        let estimate = extra >= StudioTiming.minimumExtra
                            ? StudioTiming.Estimate(studioLength: studioLength.rounded(), extra: extra.rounded(), copies: 0) : nil
                        self?.setStudioGuess(id, estimate: estimate, studioOnly: true)
                    }
                }
                self?.apply(record: cached, trackID: id)
                self?.lookupTrace = ["used the copy saved on this Mac (\(cached.hasSynced ? "timed" : "text only"), \(Int(cached.duration ?? 0)) s); use Reload to look again"]
                EventLog.shared.note("lyrics: used the copy saved on this Mac")
                // A timed copy that is a second or more off in length from this song was timed
                // against a different cut, so its lines come early or late. Show it, but look
                // for a closer one, at most once an hour.
                // A match the person picked by hand is theirs and is never replaced.
                let heard = self?.wasHeard(cached, for: id) == true
                let pickedByHand = heard || cache.load(key: Self.handPickedKey(id)) != nil
                let offInLength = cached.hasSynced && !LyricsProvider.lengthFits(cached, query)
                let studioTimed = cache.load(key: Self.studioTimedKey(id)) != nil
                let recheckLength = offInLength && !pickedByHand && !studioTimed && (cache.age(key: id) ?? 0) > 3600
                // Copies saved before other copies were compared (0.7.3 and earlier) are looked at
                // once more, in case the one kept is timed differently from most of the rest.
                let recheckTiming = cached.hasSynced && cached.id > 0 && !pickedByHand
                    && cache.load(key: Self.timingCheckedKey(id)) == nil
                if isYouTube, cached.hasSynced, cached.id > 0, !pickedByHand, !studioTimed, query.duration > 0,
                   cache.load(key: Self.studioCheckedKey(id)) == nil {
                    // A copy saved before this was looked at: is it timed to a recording shorter than this video?
                    cache.save(cached, key: Self.studioCheckedKey(id))
                    let estimate = await provider.studioEstimate(for: cached, query: query)
                    if !Task.isCancelled, self?.loadedTrackID == id, let estimate {
                        cache.save(Self.studioFlag(cached, studioLength: estimate.studioLength), key: Self.studioTimedKey(id))
                        self?.lookupTrace.append("these lyrics are timed to a \(Int(estimate.studioLength)) s recording; this video is \(Int(estimate.extra)) s longer")
                        EventLog.shared.note("lyrics: the saved copy is timed to the studio recording, \(Int(estimate.extra)) s shorter than the video")
                        self?.setStudioGuess(id, estimate: estimate, studioOnly: false)
                    }
                }
                if words != nil, cached.hasSynced, cached.id > 0, !pickedByHand, !WordTimingUpgrade.hasWords(cached),
                   cache.load(key: Self.wordsCheckedKey(id, sources: wordSources)) == nil {
                    // A copy saved before word timing was turned on: ask once whether a word-timed copy agrees with it.
                    cache.save(cached, key: Self.wordsCheckedKey(id, sources: wordSources))
                    let timed = await provider.wordTimedCopy(for: cached, query: query, sources: wordSources, names: names, isVideo: isVideo)
                    if !Task.isCancelled, self?.loadedTrackID == id {
                        self?.lookupTrace += timed.trace
                        if let better = timed.record {
                            cache.save(better, key: id)
                            EventLog.shared.note("lyrics: swapped in word-timed lyrics from \(LyricSourceName.name(forRecordID: better.id))")
                            self?.apply(record: better, trackID: id)
                            return
                        }
                    }
                }
                if isYouTube, !wordSources.isEmpty, cached.hasSynced, !pickedByHand, !WordTimingUpgrade.hasWords(cached),
                   cache.load(key: Self.shiftedCheckedKey(id)) == nil {
                    // A video's copy saved before word timing could be moved onto a video: ask once.
                    cache.save(cached, key: Self.shiftedCheckedKey(id))
                    let moved = await provider.shiftedWordCopy(for: cached, query: query, sources: wordSources, alsoAsPlaying: true)
                    if !Task.isCancelled, self?.loadedTrackID == id {
                        self?.lookupTrace += moved.trace
                        if let better = moved.record {
                            cache.save(better, key: id)
                            EventLog.shared.note("lyrics: word timing moved onto the video")
                            self?.apply(record: better, trackID: id)
                            return
                        }
                    }
                }
                if !cache.isStale(key: id, record: cached, maxAge: staleAfter) && !recheckLength && !recheckTiming { return }
                // Saved without timing a while ago: show it, but look again in case a timed copy exists now.
            }
            let started = ProcessInfo.processInfo.systemUptime
            do {
                let showEarly: @Sendable (LRCLIBRecord) async -> Void = { [weak self] record in
                    await self?.showEarly(record, trackID: id, after: ProcessInfo.processInfo.systemUptime - started)
                }
                var result: LookupResult
                if let listed = browser.listedSong(for: id) {
                    // One song of a long video: the names on its list decide, and its length on the list only helps.
                    result = try await provider.lookupListed(
                        listed.song, line: listed.line, videoTitle: listed.videoTitle, length: query.duration, first: handTimed, extra: extra,
                        words: wordSources, names: names == nil ? nil : AppleSongNames(), early: showEarly).result
                } else {
                    result = try await provider.lookup(query, first: handTimed, extra: extra, words: words, moreWords: moreWords, names: names, isVideo: isVideo, anyLength: anyLength, early: showEarly)
                }
                // Also when the first answer is text only: a timed copy may exist under the other reading.
                if isYouTube, result.record?.hasSynced != true, result.failure == nil {
                    // The title may not have been read as a song and an artist the right way (or
                    // at all): search the database for what the title says, and keep a record only
                    // when its own track name stands in the title and its length agrees.
                    let videoID = String(id.dropFirst("youtube:".count))
                    let text = await MainActor.run { browser.videoText(for: videoID) }
                    if let text, !Task.isCancelled {
                        let again = try await provider.lookupVideo(text, query: query, words: wordSources, names: names, seen: result.candidates)
                        result.trace += ["looked at the video's title again, not only as \"\(query.title)\" by \"\(query.artist)\":"] + again.trace
                        if let found = again.record, found.hasSynced || result.record == nil {
                            result.record = found
                            result.studioOnly = again.studioOnly
                            result.speed = again.speed
                            let known = Set(result.candidates.map(\.id))
                            result.candidates += again.candidates.filter { !known.contains($0.id) }
                            result.timingBase = again.timingBase
                        } else if result.record == nil {
                            result.failure = again.failure
                        }
                        if result.record?.hasSynced != true, names != nil, let extra, let studio = await provider.studioCopy(for: query, from: extra, lengths: AppleSongNames()) {
                            result.trace += studio.trace
                            result.record = studio.record
                            result.studioOnly = true
                            result.failure = nil
                        }
                    }
                }
                guard !Task.isCancelled, self?.loadedTrackID == id else { return }
                // A video titled "(Instrumental)" is the song without its singing, however well its length fits the
                // song's lyrics. (The title is read again here, since reading it as a song can drop the word.)
                if isYouTube {
                    let videoID = String(id.dropFirst("youtube:".count))
                    let said = await MainActor.run { browser.videoText(for: videoID)?.title ?? "" }
                    if SongVersion.isInstrumental(said) { SongVersion.settle(&result, for: query) }
                }
                let took = String(format: "%.1f s", ProcessInfo.processInfo.systemUptime - started)
                if let found = result.record, let wanted = self?.wantedVariety(for: id, query: query) {
                    // The title or the video says Cantonese or Mandarin: use the copy that matches.
                    let versions = LyricsVersions.versions(of: found, among: result.candidates, duration: query.duration)
                    if let better = LyricsVersions.preferred(wanted, current: found, among: versions) {
                        result.trace.append("  the title says \(wanted.rawValue): using #\(better.record.id) (starts \"\(better.firstLine)\") instead of #\(found.id)")
                        result.record = better.record
                        result.timingBase = nil
                    } else if versions.count > 1 {
                        result.trace.append("  \(versions.count) versions of these lyrics exist; \(wanted.rawValue) is what the title says, and the one in use fits")
                    }
                } else if let found = result.record {
                    let count = LyricsVersions.versions(of: found, among: result.candidates, duration: query.duration).count
                    if count > 1 { result.trace.append("  \(count) different versions of these lyrics exist (for example Mandarin and Cantonese); \"Try Another Version\" in the menu switches") }
                }
                // A video is seldom the studio recording: when the copy's timing is that recording's, say how much
                // longer the video is, whatever length the copy was labelled with.
                var studio: StudioTiming.Estimate?
                if isYouTube, let record = result.record, record.hasSynced, query.duration > 0 {
                    studio = StudioTiming.estimate(chosen: result.timingBase ?? record, among: result.candidates, videoLength: query.duration)
                    if let studio {
                        result.trace.append("  these lyrics are timed to a \(Int(studio.studioLength)) s recording (\(studio.copies) copies agree); this video is \(Int(studio.extra)) s longer")
                    }
                }
                self?.lookupTrace = (captionNote.map { [$0] } ?? []) + result.trace
                if let record = result.record {
                    EventLog.shared.note("lyrics: found online in \(took) (\(record.hasSynced ? "timed" : "text only"))")
                    cache.save(record, key: id)
                    cache.save(record, key: Self.timingCheckedKey(id))
                    cache.removeMiss(key: Self.missKey(id))
                    if isYouTube || result.studioOnly {
                        cache.save(record, key: Self.studioCheckedKey(id))
                        if let speed = result.speed {
                            cache.save(Self.studioFlag(record, studioLength: speed.studioLength), key: Self.studioTimedKey(id))
                            cache.save(record, key: Self.speedScaledKey(id))
                            EventLog.shared.note(String(format: "lyrics: the studio recording's times multiplied by %.3f (the title says the speed was changed), a guess for this song", speed.factor))
                        } else if studio != nil || result.studioOnly {
                            cache.remove(key: Self.speedScaledKey(id))
                            cache.save(Self.studioFlag(record, studioLength: studio?.studioLength ?? 0), key: Self.studioTimedKey(id))
                            let shorter = studio.map { String(format: ", %.0f s shorter than the video", $0.extra) } ?? ""
                            EventLog.shared.note("lyrics: timed to the studio recording" + shorter + ", a guess for this video")
                        } else {
                            cache.remove(key: Self.studioTimedKey(id))
                            cache.remove(key: Self.speedScaledKey(id))
                        }
                        self?.setStudioGuess(id, estimate: studio, studioOnly: result.studioOnly, speed: result.speed?.factor ?? 0)
                    }
                    if saveToFolder, canSave, record.hasSynced, let folderPath {
                        let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
                        Task.detached { LyricsFolder.save(record, title: query.title, artist: query.artist, in: folder) }
                    }
                    self?.apply(record: record, trackID: id)
                    // A copy that fits the video's length but leaves a long stretch of the video after its last line may
                    // be labelled with the video's length and timed to the studio recording: ask the copies of the same
                    // song, which are few enough to be found by the copy's own name and artist.
                    if isYouTube, studio == nil, !result.studioOnly, record.hasSynced, query.duration > 0,
                       LyricSync.introGuess(lines: LRC.parse(record.syncedLyrics ?? ""), duration: query.duration) != nil,
                       let estimate = await provider.studioEstimate(for: result.timingBase ?? record, query: query),
                       !Task.isCancelled, self?.loadedTrackID == id {
                        cache.save(Self.studioFlag(record, studioLength: estimate.studioLength), key: Self.studioTimedKey(id))
                        self?.lookupTrace.append("these lyrics are timed to a \(Int(estimate.studioLength)) s recording (\(estimate.copies) copies agree); this video is \(Int(estimate.extra)) s longer")
                        EventLog.shared.note("lyrics: the copy is timed to the studio recording, \(Int(estimate.extra)) s shorter than the video")
                        self?.setStudioGuess(id, estimate: estimate, studioOnly: false)
                    }
                } else if let cached {
                    cache.save(cached, key: id)    // nothing better; check again in a few days
                } else if await useSongTags() {
                    return
                } else if await useDescription() {
                    return
                } else if await useVocaDB() {
                    return
                } else if let failure = result.failure {
                    EventLog.shared.note("lyrics: lookup failed after \(took): \(failure)")
                    self?.lookupFailures += 1
                    self?.status = .error(failure)
                } else {
                    EventLog.shared.note("lyrics: none found online (\(took))")
                    cache.saveMiss(key: Self.missKey(id))
                    self?.status = .notFound
                    self?.readOut(id, near: result.candidates)
                    self?.hearOut(id, near: result.candidates)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self?.loadedTrackID == id, cached == nil else { return }
                if await useSongTags() { return }
                EventLog.shared.note("lyrics: lookup error: \(error.localizedDescription)")
                self?.lookupFailures += 1
                self?.status = .error(error.localizedDescription)
            }
        }
    }

    private var shownEarly: LRCLIBRecord?

    /// The lines, as soon as they are known; the time of every word is still being looked for.
    private func showEarly(_ record: LRCLIBRecord, trackID: String, after seconds: Double) {
        guard trackID == loadedTrackID, status == .loading else { return }
        EventLog.shared.note(String(format: "lyrics: lines after %.1f s, looking for the time of every word", seconds))
        apply(record: record, trackID: trackID, settled: false)
        shownEarly = record
    }

    /// `settled`: nothing more is coming, so it is worth lining these up.
    private func apply(record: LRCLIBRecord, trackID: String, settled: Bool = true) {
        guard trackID == loadedTrackID else { return }
        let already = settled && shownEarly == record && currentRecord == record && status == .synced
        shownEarly = nil
        if record.id != AutoLyrics.recordID, autoLyrics.remove(trackID) != nil { captionLyrics.remove(trackID) }
        // What listening found belongs to the copy of the lyrics that was listened against.
        if let measured = heardRecord[trackID], measured != record.id { forgetListening(for: trackID) }
        if !already { show(record, trackID: trackID) }
        guard settled else { return }
        if trackID.hasPrefix("youtube:"), status == .synced { startAlignment(for: trackID) }
        if status == .synced { startListening(for: trackID) } else { timeByHearing(record, for: trackID) }
    }

    private func show(_ record: LRCLIBRecord, trackID: String) {
        currentRecord = record
        let duration = snapshot?.duration ?? (record.duration ?? 0)
        if let lyrics = Lyrics.make(from: record, duration: duration, allowUnsynced: true) {
            if lyrics.isInstrumental {
                lines = []
                status = .instrumental
            } else {
                rawLines = lyrics.lines
                lines = lyrics.kind == .synced ? puttingRight(LyricSync.stretched(lyrics.lines, by: store.prefs.trackScales[trackID] ?? 1), for: trackID) : lyrics.lines
                status = lyrics.kind == .synced ? .synced : .estimated
            }
        } else {
            lines = []
            status = record.hasPlainText ? .untimed : .notFound
        }
        currentIndex = nil
        clearItems()
        tick()
    }

    /// The lines with what is remembered about this song put right, and its shift taken up.
    private func puttingRight(_ plain: [LyricLine], for id: String) -> [LyricLine] {
        repair = nil
        if store.prefs.listenToAlign, let timing = songTimings[id], timing.fingerprint == SongTiming.fingerprint(of: plain) {
            if heardOffsets[id] == nil {
                heardOffsets[id] = timing.shift == 0 ? nil : timing.shift
                if timing.shift != 0 { dropLengthGuess(for: id) }
                remembered.insert(id)
                listenNotes[id] = String(format: "remembered from the last time: %+.2f s", timing.shift)
            }
            if timing.changesLines {
                repair = timing
                return WordPace.filled(timing.repaired(plain, shownLater: movedByFinding(id)))
            }
        } else if remembered.remove(id) != nil {
            // That was for another copy of the lyrics.
            heardOffsets[id] = nil
        }
        return WordPace.filled(plain)
    }

    /// How much later than their times this song's lines are shown because of what was found out, not because the person said so.
    private func movedByFinding(_ id: String) -> Double {
        (heardOffsets[id] ?? 0) + (store.prefs.youTubeAlign ? (autoOffsets[id] ?? 0) : 0)
    }

    /// The lines as the source timed them, which is what listening compares with.
    private var plainLines: [LyricLine] {
        guard repair != nil, let id = snapshot?.trackID else { return lines }
        return LyricSync.stretched(rawLines, by: store.prefs.trackScales[id] ?? 1)
    }

    /// The line being sung, on a card in the cover's colours, copied to the clipboard as a picture.
    var canCopyLineAsPicture: Bool {
        guard snapshot != nil, let text = currentText else { return false }
        return !text.isEmpty && text != "♪"
    }

    func copyLineAsPicture() {
        guard let snap = snapshot, let text = currentText, !text.isEmpty, text != "♪" else {
            showToast(tr("No line to copy right now"))
            return
        }
        guard let image = LyricCard.render(line: text, title: snap.title, artist: snap.artist, cover: artwork, seed: snap.trackID) else {
            showToast(tr("The picture could not be made"))
            return
        }
        LyricCard.copy(image, text: text)
        showToast(tr("Copied this line as a picture"))
    }

    // MARK: Lining the lyrics up with a video

    /// Seconds to add to the lyrics' timing for a video that starts with something before the song,
    /// found by comparing the lyrics with the video's own automatic captions.
    private var autoOffsets: [String: Double] = [:]
    private var alignNotes: [String: String] = [:]
    private var alignAttempted = Set<String>()
    /// Videos whose own captions are the lyrics: those are timed to the video already.
    private var captionLyrics = Set<String>()
    private var alignTask: Task<Void, Never>?

    private func forgetAlignment(for id: String) {
        autoOffsets[id] = nil
        alignNotes[id] = nil
        alignAttempted.remove(id)
        studioGuesses[id] = nil
        forgetListening(for: id)
    }

    // MARK: Lining the lyrics up by listening to the music

    /// Seconds to add to the lyrics' timing, found by listening to the music and hearing when the
    /// words are sung (`AudioListener`). Only with the setting on, and only for the copy of the
    /// lyrics that was listened against.
    private var heardOffsets: [String: Double] = [:]
    /// What was found out about songs heard before, from the first second of them on.
    let songTimings: SongTimingStore
    /// Songs whose shift was put back from there and not heard again yet.
    private var remembered = Set<String>()
    /// The break and single lines put right in the lines on the screen.
    private var repair: SongTiming?
    private var heardRecord: [String: Int] = [:]
    private var listenAttempted = Set<String>()
    private var listenNotes: [String: String] = [:]
    private var listenTask: Task<Void, Never>?
    /// Following when somebody sings, which goes on beside listening for words.
    private var singingTask: Task<Void, Never>?
    /// What following the singing makes of each song so far, sure or not.
    private var singingAnswers: [String: SingingFinder.Answer] = [:]
    private var singingNotes: [String: String] = [:]
    private var wordNotes: [String: String] = [:]
    /// Songs moved to where their words were heard, which is finer than following the singing alone.
    private var wordsPlaced = Set<String>()
    private var listenFailures: [String: String] = [:]
    /// The languages the person has been told this Mac cannot listen in.
    private var toldToAdd = Set<String>()
    /// Songs whose lyrics wait for the first line to be heard (nothing is shown as sung until it is).
    private var holdingFirstLine = Set<String>()
    /// How far into the song the wait for the first line goes on (then the lyrics follow their own timing,
    /// and listening goes on in case the first line is heard later after all).
    private var holdLimits: [String: Double] = [:]
    /// A song that has played no longer than this is listened to from its start, for the first line.
    private static let firstLineStartWindow = 25.0
    /// The song being listened to right now, for the buttons and the note that say so.
    @Published private(set) var listeningTrack: String?

    var isListeningNow: Bool { listeningTrack != nil && listeningTrack == snapshot?.trackID }
    /// Why listening did not settle the timing of the song that is playing, if it did not.
    var listenFailure: String? { snapshot.flatMap { listenFailures[$0.trackID] } }

    /// "Check by listening": listens to the song now, whether or not the setting is on.
    func listenNow() {
        guard let id = snapshot?.trackID, loadedTrackID == id else { return }
        listenAttempted.remove(id)
        startListening(for: id, force: true)
    }

    func cancelListening() {
        listenTask?.cancel()
        listenTask = nil
        singingTask?.cancel()
        listeningTrack = nil
        if let id = snapshot?.trackID {
            listenNotes[id] = "stopped"
            holdingFirstLine.remove(id)
        }
        objectWillChange.send()
        tick()
    }

    private func forgetListening(for id: String) {
        heardOffsets[id] = nil
        heardRecord[id] = nil
        listenNotes[id] = nil
        listenFailures[id] = nil
        listenAttempted.remove(id)
        holdingFirstLine.remove(id)
        singingAnswers[id] = nil
        singingNotes[id] = nil
        wordNotes[id] = nil
        wordsPlaced.remove(id)
        if loadedTrackID == id {
            singingTask?.cancel()
            listenTask?.cancel()
            listenTask = nil
            if listeningTrack == id { listeningTrack = nil }
        }
    }

    /// Stops listening, and forgets what it found, when the setting is turned off.
    private func stopListening() {
        hearOutTask?.cancel()
        hearingOutTrack = nil
        listenTask?.cancel()
        listenTask = nil
        singingTask?.cancel()
        singingAnswers.removeAll()
        singingNotes.removeAll()
        wordNotes.removeAll()
        wordsPlaced.removeAll()
        heardOffsets.removeAll()
        remembered.removeAll()
        if repair != nil { restretchLines() }
        heardRecord.removeAll()
        holdingFirstLine.removeAll()
        listenAttempted.removeAll()
        listenNotes.removeAll()
        listenFailures.removeAll()
        listeningTrack = nil
        objectWillChange.send()
        tick()
    }

    /// A guess from the video's length that the lyrics are late or early is no longer wanted once
    /// the sound itself has said where they are.
    private func dropLengthGuess(for id: String) {
        guard studioGuesses[id] != nil else { return }
        studioGuesses[id] = nil
        autoOffsets[id] = nil
        objectWillChange.send()
        tick()
    }

    /// Songs the person asked to have checked, with the button.
    private var forcedListening: Set<String> = []

    /// `force`: the person asked for it with the button, so the setting does not matter, and neither does a
    /// time they set themselves (what is heard is measured against the lyrics' own times, not against theirs).
    private func startListening(for id: String, force: Bool = false) {
        guard force || store.prefs.listenToAlign, !demoMode, status == .synced, !listenAttempted.contains(id),
              !captionLyrics.contains(id), lines.count >= 8, let recordID = currentRecord?.id else { return }
        // A time the person set is listened to as well: set long ago, or by a stray click, it can be far off.
        let own = !force && (store.prefs.trackOffsets[id] ?? 0) != 0
        guard !own || (!store.prefs.ownTimesFinal.contains(id) && store.prefs.trackScales[id] == nil) else {
            listenNotes[id] = "not listened: you set a time for this song yourself, after it was heard"
            return
        }
        let plain = plainLines
        let source = plain.map { (time: $0.time, text: $0.text) }
        listenAttempted.insert(id)
        heardRecord[id] = recordID
        if force { forcedListening.insert(id) } else { forcedListening.remove(id) }
        followSinging(for: id, plain: plain, force: force)
        if !force, remembered.contains(id) { return }
        if own {
            listenNotes[id] = "you set a time for this song yourself: it is only checked against the singing"
            return
        }
        guard let language = AudioListening.language(of: source.map(\.text)) else {
            listenNotes[id] = "speech recognition is not used for this language, only the singing"
            return
        }
        let video = id.hasPrefix("youtube:")
        let performance = video && YouTubeTitle.isPerformance(browser.videoText(for: String(id.dropFirst("youtube:".count)))?.title ?? "")
        // A video can start with an intro, a song does not: the range of shifts tried follows from that.
        // No line can be sung before the song begins or after it ends.
        let length = snapshot?.duration ?? 0
        let range = ShiftCheck.allowed(
            video ? (performance ? LyricAlignment.performanceRange : LyricAlignment.range) : AudioListening.songRange, lines: source, duration: length)
        let firstRange = ShiftCheck.allowed(video ? FirstLineListening.range : AudioListening.songRange, lines: source, duration: length)
        // A song that has only just begun is listened to from its start, until its first line is heard.
        let atStart = !force && (snapshot?.position(at: ProcessInfo.processInfo.systemUptime) ?? .infinity) <= Self.firstLineStartWindow
        listenTask?.cancel()
        listenNotes[id] = atStart ? "waiting for the first line" : "waiting for the song to get going"
        listenFailures[id] = nil
        listeningTrack = id
        // Only a video whose lyrics are timed to another recording waits for the first line to be heard, and only for a
        // little: holding back lyrics that are right does more harm than showing ones that are a little off.
        if atStart, video, studioGuesses[id] != nil {
            let expected = max(0, (source.first?.time ?? 0) + effectiveOffset(for: id))
            holdLimits[id] = expected + 8
            holdingFirstLine.insert(id)
            showToast(tr("Listening for the first line…"), seconds: 3)
        }
        objectWillChange.send()
        if atStart { tick() }
        listenTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.holdingFirstLine.remove(id) != nil {
                    self.objectWillChange.send()
                    self.tick()
                }
                if self.listeningTrack == id { self.listeningTrack = nil }
            }
            // A video's own captions, when it has them, are asked first and say the same thing without listening.
            if video { await self.alignTask?.value }
            guard !Task.isCancelled, self.loadedTrackID == id else { return }
            if !force, self.alignNotes[id]?.hasPrefix("lined up with the video's captions") == true {
                self.listenNotes[id] = "not listened: the video's captions already lined the lyrics up"
                return
            }
            let reading: @MainActor () -> AudioListener.Reading? = { [weak self] in
                guard let self, self.loadedTrackID == id, let snap = self.snapshot, snap.trackID == id else { return nil }
                return AudioListener.Reading(
                    position: snap.position(at: ProcessInfo.processInfo.systemUptime), playing: snap.isPlaying, rate: snap.rate
                )
            }
            let progress: @MainActor (String) -> Void = { [weak self] text in
                guard let self, self.loadedTrackID == id else { return }
                self.listenNotes[id] = text
                self.objectWillChange.send()
            }
            if atStart {
                // The first line can come late in a video with an intro of its own.
                let deadline = min(240, max(90, (source.first?.time ?? 0) + 70, self.holdLimits[id] ?? 0))
                let outcome = await AudioListener.shared.listenForFirstLine(
                    lines: source, language: language, deadline: deadline, range: firstRange, reading: reading, progress: progress
                )
                guard !Task.isCancelled, self.loadedTrackID == id else { return }
                guard outcome.isWorthMore else {
                    self.finishListening(outcome, for: id, firstLine: true)
                    return
                }
                // The first lines were not made out. The rest of the song has many more to go by.
                self.listenNotes[id] = "did not hear the first line, listening to the rest of the song"
                if self.holdingFirstLine.remove(id) != nil { self.tick() }
            }
            try? await Task.sleep(nanoseconds: atStart ? 200_000_000 : 3_000_000_000)
            guard !Task.isCancelled, self.loadedTrackID == id else { return }
            let outcome = await AudioListener.shared.listen(
                lines: source, language: language, range: range, reading: reading, progress: progress
            )
            guard !Task.isCancelled, self.loadedTrackID == id else { return }
            self.finishListening(outcome, for: id, firstLine: false)
        }
    }

    /// Follows when somebody sings, in any language, and moves the lyrics once it is sure where they belong. It goes on
    /// after that: with more of the song heard the answer gets finer.
    private func followSinging(for id: String, plain: [LyricLine], force: Bool) {
        guard #available(macOS 14.2, *) else { return }
        singingTask?.cancel()
        singingAnswers[id] = nil
        singingNotes[id] = nil
        let video = id.hasPrefix("youtube:")
        let performance = video && YouTubeTitle.isPerformance(browser.videoText(for: String(id.dropFirst("youtube:".count)))?.title ?? "")
        // Lyrics that were chosen by what is sung can be timed to any recording of the song.
        let chosen = pickedByEar.contains(id)
        let duration: Double = snapshot?.duration ?? 0
        // A song of a long video can have lost its start to the one before it, or begin later than its list says.
        let widest: ClosedRange<Double> = performance || chosen ? -60...90 : (video ? LyricAlignment.range : id.hasPrefix("ytchapter:") ? -30...30 : AudioListening.songRange)
        let range: ClosedRange<Double> = ShiftCheck.allowed(widest, lines: plain.map { (time: $0.time, text: $0.text) }, duration: chosen ? 0 : duration)
        let mark = SongTiming.fingerprint(of: plain)
        // Words heard before need not be heard again. Ones that came with the lyrics are heard too, to see whether they fit this recording.
        let known = songTimings[id].flatMap { $0.fingerprint == mark ? $0 : nil } ?? SongTiming(fingerprint: mark, shift: 0, sureness: 0)
        let hearWords = duration > 0 && duration <= 1200 && (force || known.needsHearing(plain))
        // What the person chose, or timed, is theirs.
        let source: Int = currentRecord?.id ?? 0
        let isFromThem = source == 0 || source == LyricsFolder.recordID || source == DescriptionLyrics.recordID
        let isTheirs: Bool = force || chosen || isFromThem || pickedByHand(id) || (store.prefs.trackOffsets[id] ?? 0) != 0
        singingTask = Task { [weak self] in
            // Lined up by captions already: only the words are listened for.
            var placed = false
            if video {
                await self?.alignTask?.value
                guard let self, !Task.isCancelled, self.loadedTrackID == id else { return }
                placed = !force && self.alignNotes[id]?.hasPrefix("lined up with the video's captions") == true
                if placed, !hearWords { return }
            }
            var taken: Double?
            var byWords = false, isSloped = false
            var others: [LRCLIBRecord] = []
            let askOthers: @MainActor () async -> [[LyricLine]] = { [weak self] in
                guard let self else { return [] }
                others = await self.lyricsToHear(for: id)
                return others.map { WordPace.filled(LRC.parse($0.syncedLyrics ?? "")) }
            }
            let ownTimesAreRight: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                if var timing = self.songTimings[id], timing.fingerprint == mark {
                    timing.heardTimes = 3
                    self.songTimings.keep(timing, for: id)
                }
                let before: String = self.wordNotes[id].map { $0 + "; " } ?? ""
                self.wordNotes[id] = before + "the word times the lyrics came with are right, so the rest is not listened to"
            }
            var heardUpTo: Double = 0
            let why = await SingingListener.shared.follow(
                song: id, lyrics: plain, duration: duration, range: range,
                reading: { [weak self] in
                    guard let self, self.loadedTrackID == id, let snap = self.snapshot, snap.trackID == id else { return nil }
                    return AudioListener.Reading(
                        position: snap.position(at: ProcessInfo.processInfo.systemUptime), playing: snap.isPlaying, rate: snap.rate)
                },
                heard: { [weak self] answer in
                    guard let self, !Task.isCancelled, self.loadedTrackID == id else { return false }
                    self.singingAnswers[id] = answer
                    heardUpTo = answer.heard
                    guard !placed, !byWords else { return true }
                    self.singingNotes[id] = String(format: "%+.2f s, %.0f%% sure after %.0f s of the song", answer.shift, answer.sureness * 100, answer.heard)
                    guard SingingFinder.isSure(answer, range: range) else { return true }
                    // Moved again only when the finer answer is really another one.
                    if let last = taken, abs(last - answer.shift) < 0.35 { return true }
                    taken = answer.shift
                    // Until most of the song was heard: a break in it is only found then.
                    if self.repair?.part == nil { self.takeSinging(answer, mark: mark, for: id) }
                    return true
                },
                settled: { [weak self] timing in
                    guard let self, !Task.isCancelled, self.loadedTrackID == id, !placed, !isSloped else { return }
                    self.takeWholeSong(timing, for: id)
                },
                hearWords: hearWords,
                expected: { [weak self] in
                    guard let self, self.loadedTrackID == id, SongTiming.fingerprint(of: self.plainLines) == mark else { return nil }
                    return SongTiming.expected(plain, timing: self.repair, shownLater: self.effectiveShift(for: id))
                },
                words: { [weak self] in self?.takeWords($0, plain: plain, mark: mark, for: id) },
                shifted: { [weak self] found, seconds in
                    guard let self, !Task.isCancelled, self.loadedTrackID == id, !placed else { return }
                    byWords = true
                    let speed: String = found.stretch == 1 ? "" : String(format: " and %+.1f%% slower", (found.stretch - 1) * 100)
                    self.singingNotes[id] = String(format: "%+.2f s", found.by) + speed + String(format: " by the words, after %.0f s of the song", seconds)
                    guard self.repair?.part == nil else { return }
                    if found.stretch == 1 {
                        self.takeSinging(SingingFinder.Answer(shift: found.by, sureness: 0.99, heard: seconds), mark: mark, for: id)
                    } else {
                        isSloped = true
                        self.takeSlope(found, plain: plain, mark: mark, for: id)
                    }
                },
                drifted: { [weak self] line, by in self?.takeDrift(from: line, by: by, mark: mark, for: id) },
                whole: { [weak self] in self?.takeWholeWords($0, plain: plain, mark: mark, for: id) },
                // A video can still go another way than the song, with a scene in the middle.
                confirmed: video ? nil : ownTimesAreRight,
                others: (placed || isTheirs) ? nil : askOthers,
                picked: { [weak self] which in
                    guard let self else { return }
                    let record: LRCLIBRecord? = others.indices.contains(which) ? others[which] : nil
                    self.takeOtherLyrics(record, for: id)
                }
            )
            // Most of the song was heard, whatever came of it.
            if let self, hearWords, heardUpTo > duration * 0.7, var timing = self.songTimings[id], timing.fingerprint == mark {
                timing.heardTimes = min(3, (timing.heardTimes ?? 0) + 1)
                self.songTimings.keep(timing, for: id)
            }
            guard let self, !Task.isCancelled, self.loadedTrackID == id else { return }
            self.singingNotes[id] = (self.singingNotes[id].map { $0 + "; " } ?? "") + "ended: " + why
        }
    }

    /// Songs whose lyrics were chosen by what is sung, among others of the same name.
    private var pickedByEar: Set<String> = []

    private func pickedByHand(_ id: String) -> Bool { cache.load(key: Self.handPickedKey(id)) != nil }

    /// Other lyrics this song could have: every copy of a song of its name with words or a timing of its own.
    private func lyricsToHear(for id: String) async -> [LRCLIBRecord] {
        guard let record = currentRecord, let snap = snapshot, snap.trackID == id, record.id != 0 else { return [] }
        let title = TrackQuery(title: snap.title, artist: snap.artist, album: snap.album, duration: snap.duration).cleaned().title
        var names = LyricsVersions.searchNames(for: title)
        for name in LyricsVersions.searchNames(for: record.trackName ?? "") where !names.contains(name) { names.append(name) }
        singingNotes[id] = "the words do not fit so far, looking for other lyrics"
        var pool: [LRCLIBRecord] = []
        // By the singer's name first: a search by a common title alone gives twenty other songs.
        for (name, artist) in names.prefix(3).map({ ($0, record.artistName) }) + names.prefix(4).map({ ($0, nil) }) {
            guard !Task.isCancelled, loadedTrackID == id else { return [] }
            if let found = try? await provider.client.search(title: name, artist: artist, query: nil) { pool += found }
        }
        let found = LyricsVersions.toHear(insteadOf: record, names: names, among: pool)
        EventLog.shared.note("lyrics: the words do not fit what is sung so far; \(found.count) other lyrics of this name will be compared")
        return found
    }

    /// What is sung are the words of `record`, or nil: the ones in use, only further away than was looked.
    private func takeOtherLyrics(_ record: LRCLIBRecord?, for id: String) {
        guard loadedTrackID == id, let used = currentRecord else { return }
        pickedByEar.insert(id)
        guard let record else {
            EventLog.shared.note("lyrics: they belong further away than was looked")
            listenAttempted.remove(id)
            startListening(for: id)
            return
        }
        EventLog.shared.note("lyrics: #\(record.id) (starts \"\(LyricsVersions.firstSungLine(record))\") fits what is sung and #\(used.id) does not, so it is used")
        forgetAlignment(for: id)
        songTimings.forget(id)
        cache.remove(key: Self.studioTimedKey(id))
        cache.remove(key: Self.speedScaledKey(id))
        cache.save(record, key: id)
        cache.save(record, key: Self.heardPickedKey(id))
        apply(record: record, trackID: id)
        showToast(tr("Found lyrics that fit what is sung"), seconds: 3)
    }

    /// Whether these lyrics were heard in this song and put right by it: then no other copy is wanted, which would have to be
    /// heard all over again.
    private func wasHeard(_ record: LRCLIBRecord, for id: String) -> Bool {
        if cache.load(key: Self.heardPickedKey(id))?.id == record.id { return true }
        guard let timing = songTimings[id], let lines = Lyrics.make(from: record, duration: snapshot?.duration ?? 0, allowUnsynced: false)?.lines else { return false }
        return timing.fingerprint == SongTiming.fingerprint(of: lines) && timing.share(of: lines) >= 0.5
    }

    /// Lyrics that are text only get the time of every word from the song itself: it is heard once, and from the next
    /// time on they are timed.
    private func timeByHearing(_ record: LRCLIBRecord, for id: String) {
        guard #available(macOS 14.2, *), store.prefs.listenToAlign, !demoMode, status == .estimated || status == .untimed, !listenAttempted.contains(id),
              let duration = snapshot?.duration, duration >= 60, duration <= 900, let text = record.plainLyrics else { return }
        let rows = TextLyrics.lines(in: text)
        guard rows.count >= 8 else { return }
        listenAttempted.insert(id)
        heardRecord[id] = record.id
        listenNotes[id] = "these lyrics are text only: the song is heard to its end to time them"
        singingTask?.cancel()
        singingTask = Task { [weak self] in
            _ = await SingingListener.shared.follow(
                lyrics: rows.enumerated().map { LyricLine(id: $0.offset, time: 0, text: $0.element) }, duration: duration, range: AudioListening.songRange,
                reading: { [weak self] in
                    guard let self, self.loadedTrackID == id, let snap = self.snapshot, snap.trackID == id else { return nil }
                    return AudioListener.Reading(
                        position: snap.position(at: ProcessInfo.processInfo.systemUptime), playing: snap.isPlaying, rate: snap.rate)
                },
                heard: { _ in true },
                settled: { _ in },
                hearWords: true,
                whole: { [weak self] heard in
                    // What this version leaves out is left out here too.
                    let kept = rows.indices.filter { !heard.absent.contains($0) }
                    let places = Dictionary(uniqueKeysWithValues: kept.enumerated().compactMap { n, i in heard.lines[i].map { (n, $0) } })
                    guard let self, let timed = TextLyrics.timed(kept.map { rows[$0] }, heard: places) else { return }
                    let better = LRCLIBRecord(id: record.id, trackName: record.trackName, artistName: record.artistName, albumName: record.albumName,
                                              duration: duration, plainLyrics: record.plainLyrics, syncedLyrics: timed)
                    self.cache.save(better, key: id)
                    // Nobody else's timing is asked for in its place: this one follows this very recording.
                    for key in [Self.timingCheckedKey(id), Self.studioCheckedKey(id)] { self.cache.save(better, key: key) }
                    EventLog.shared.note("lyrics without times were timed by hearing the song (\(heard.lines.count) of \(rows.count) lines)")
                    guard self.loadedTrackID == id, self.currentRecord?.id == record.id else { return }
                    self.apply(record: better, trackID: id)
                    self.listenNotes[id] = "timed by hearing the song"
                    self.showToast(tr("Lined up by listening"))
                }
            )
        }
    }

    // MARK: No lyrics found

    /// Songs that show a video's automatic captions because nothing else was found. The search for their lyrics goes on.
    private var autoLyrics = Set<String>()
    private func isMissing(_ id: String) -> Bool { loadedTrackID == id && (status == .notFound || autoLyrics.contains(id)) }
    private var readOutTask: Task<Void, Never>?
    private var readOutNotes: [String: String] = [:]
    private static func autoKey(_ id: String) -> String { "auto-captions-" + id }

    /// Nothing was found for a video, or for one song of a long one. Its automatic captions have most of the words, each with its
    /// time, and all of the video at once. So they say which song it is, by what it repeats and by comparing it with lyrics, without
    /// waiting for it to be sung. Until that is known, and when it never is, they are shown themselves.
    private func readOut(_ id: String, near: [LRCLIBRecord] = []) {
        readOutTask?.cancel()
        guard store.prefs.youTubeAutoLyrics, !demoMode, loadedTrackID == id, status == .notFound, let snap = snapshot, snap.trackID == id,
              let place = browser.captionPlace(of: id) else { return }
        let isMix = id.hasPrefix("youtube:") && snap.duration >= TrackList.shortestVideo
        let query = TrackQuery(title: snap.title, artist: snap.artist, album: snap.album, duration: snap.duration).cleaned()
        if let saved = cache.load(key: Self.autoKey(id)) { showAuto(saved, for: id) }
        readOutTask = Task { [weak self] in
            guard let self else { return }
            self.browser.requestAlignmentCaptions(for: place.video)
            var outcome = self.browser.alignmentOutcome(for: place.video), waited = 0.0
            while outcome == .pending, waited < 40 {
                try? await Task.sleep(nanoseconds: 300_000_000)
                waited += 0.3
                guard !Task.isCancelled, self.isMissing(id) else { return }
                outcome = self.browser.alignmentOutcome(for: place.video)
            }
            guard !Task.isCancelled, self.isMissing(id) else { return }
            guard case .ready(let json) = outcome else {
                if case .unavailable(let why) = outcome { self.readOutNotes[id] = why } else { self.readOutNotes[id] = "the captions did not arrive in time" }
                return
            }
            let all = AutoLyrics.sung(YouTubeCaptions.words(json3: json)).map { CaptionWord(time: $0.time - place.start, text: $0.text) }
            let words = isMix ? all : all.filter { $0.time > -2 && $0.time < snap.duration }
            self.readOutNotes[id] = "\(words.count) words"
            if let record = AutoLyrics.record(from: words, title: snap.title, artist: snap.artist, length: snap.duration) {
                self.cache.save(record, key: Self.autoKey(id))
                if !self.autoLyrics.contains(id) { self.showAuto(record, for: id) }
            }
            // Which song it is. A long video is read around the place that is playing, and again when that has moved on.
            var search = HeardSongSearch(names: isMix ? [] : LyricsVersions.searchNames(for: query.title), artist: isMix ? nil : query.artist)
            search.add(near)
            if isMix { search.add(self.cache.recent(limit: 300)) }
            let client = self.provider.client
            var failures = 0
            repeat {
                let now = self.snapshot?.position(at: ProcessInfo.processInfo.systemUptime) ?? 0
                let part = isMix ? words.filter { $0.time > now - 75 && $0.time < now + 200 } : words
                while true {
                    if let found = search.found(in: part, reach: .infinity) {
                        self.takeHeardSong(found.record, shift: found.match.shift, how: "\(found.match.words) words of the video's captions in \(found.match.runs) places", for: id)
                        return
                    }
                    let questions = failures < 3 ? search.next(after: part, limit: 2) : []
                    guard !questions.isEmpty else { break }
                    for question in questions {
                        guard !Task.isCancelled, self.isMissing(id) else { return }
                        do { search.add(try await client.search(title: question.title, artist: question.artist, query: nil)); failures = 0 } catch { failures += 1 }
                        try? await Task.sleep(nanoseconds: 400_000_000)
                    }
                    guard !Task.isCancelled, self.isMissing(id) else { return }
                }
                self.readOutNotes[id] = "\(words.count) words, compared with \(search.count) lyrics, none of which they are"
                guard isMix else { return }
                // The next song, or another place.
                repeat {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard !Task.isCancelled, self.isMissing(id), let snap = self.snapshot else { return }
                    if abs(snap.position(at: ProcessInfo.processInfo.systemUptime) - now) > 60 { break }
                } while true
                search.goOn()
            } while true
        }
    }

    private func showAuto(_ record: LRCLIBRecord, for id: String) {
        guard isMissing(id) else { return }
        autoLyrics.insert(id)
        // They have their own times, which nothing else has to put right.
        captionLyrics.insert(id)
        apply(record: record, trackID: id)
        EventLog.shared.note("lyrics: no lyrics found, showing the video's automatic captions")
        showToast(tr("No lyrics found. These are YouTube's automatic captions, so some words are wrong."), seconds: 5)
    }

    /// The song without lyrics that is being listened to, to find out which one it is.
    @Published private(set) var hearingOutTrack: String?
    var isHearingOut: Bool { hearingOutTrack != nil && hearingOutTrack == snapshot?.trackID }
    private var hearOutTask: Task<Void, Never>?
    private var hearOutNotes: [String: String] = [:]

    /// Nothing was found by this song's name. It is listened to instead, in two ways at once. Lyrics it could have are held
    /// against the sounds that are sung, which works in any language: songs with a name like it, in a long video songs of
    /// whoever its title names, and the lyrics saved on this Mac. And the words macOS makes out, which are few, say what else to search for.
    /// In a long video without a list of its songs this finds them one after the other.
    private func hearOut(_ id: String, near: [LRCLIBRecord] = []) {
        guard #available(macOS 14.2, *), store.prefs.listenToAlign, store.prefs.hearWhenMissing, !demoMode, isMissing(id),
              let snap = snapshot, snap.trackID == id, snap.duration >= 60, snap.duration < 6 * 3_600 else { return }
        let isMix = id.hasPrefix("youtube:") && snap.duration >= TrackList.shortestVideo
        guard isMix || !cache.isRecentMiss(key: Self.heardOutKey(id), maxAge: 7 * 86_400) else {
            hearOutNotes[id] = "listened to it before without finding out which song it is"
            return
        }
        let query = TrackQuery(title: snap.title, artist: snap.artist, album: snap.album, duration: snap.duration).cleaned()
        let names = isMix ? [] : LyricsVersions.searchNames(for: query.title)
        let reading: @MainActor () -> AudioListener.Reading? = { [weak self] in
            guard let self, self.isMissing(id), let now = self.snapshot, now.trackID == id else { return nil }
            return AudioListener.Reading(position: now.position(at: ProcessInfo.processInfo.systemUptime), playing: now.isPlaying, rate: now.rate)
        }
        hearingOutTrack = id
        hearOutNotes[id] = "listening"
        EventLog.shared.note("lyrics: none found, so the song is listened to")
        hearOutTask?.cancel()
        listenTask?.cancel()
        singingTask?.cancel()
        let search = HeardOut(names: names, artist: query.artist)
        search.lyrics.add(near)
        if isMix { search.lyrics.add(cache.recent(limit: WordModel.isOnMains ? 150 : 50)) }
        singingTask = Task { [weak self] in
            guard let self else { return }
            let gathering = Task { @MainActor in await self.gather(into: search, names: names, query: query, isMix: isMix, for: id) }
            defer { gathering.cancel() }
            // A song starts within a minute and a half of where its lyrics say. One of a long video can be anywhere in it.
            let range: ClosedRange<Double>? = isMix ? nil : id.hasPrefix("youtube:") || id.hasPrefix("ytchapter:") ? -60...90 : -30...30
            let answer = await SingingListener.shared.recognize(range: range, isLong: isMix, reading: reading, candidates: { search.lyrics.timed }) { [weak self] seconds, compared in
                self?.hearOutNotes[id] = "listened to \(Int(seconds)) s and compared it with \(compared) lyrics"
            }
            guard !Task.isCancelled, self.loadedTrackID == id else { return }
            if let found = answer.found {
                self.takeHeardSong(found.record, shift: found.shift, how: "the sounds that are sung, among \(search.lyrics.timed.count)", for: id)
            } else {
                self.hearOutNotes[id] = (self.hearOutNotes[id].map { $0 + "; " } ?? "") + "ended: " + answer.why
                // Two and a half minutes of it did not fit any: once is enough for now.
                if !isMix, answer.why.hasPrefix("none of them") { self.cache.saveMiss(key: Self.heardOutKey(id)) }
                // Speech recognition makes out too little of most songs to go on alone.
                self.hearOutTask?.cancel()
                if self.hearingOutTrack == id { self.hearingOutTrack = nil }
            }
        }
        hearOutTask = Task { [weak self] in
            guard let self else { return }
            var failures = 0
            var asking: Task<Void, Never>?
            let client = self.provider.client
            let why = await AudioListener.shared.writeDown(languages: Self.languagesToHear(query), reading: reading) { [weak self] words, seconds in
                guard let self, self.isMissing(id) else { return false }
                if let found = search.lyrics.found(in: words) {
                    self.takeHeardSong(found.record, shift: found.match.shift, how: "\(found.match.words) words in \(found.match.runs) places", for: id)
                    return false
                }
                // One round of questions at a time, and none while the database does not answer.
                guard asking == nil, failures < 3 else { return true }
                // On battery not for hours on end.
                if seconds > 600, !WordModel.isOnMains { return false }
                let questions = search.lyrics.next(after: words)
                guard !questions.isEmpty else { return true }
                asking = Task { @MainActor [weak self] in
                    defer { asking = nil }
                    for question in questions {
                        guard !Task.isCancelled, self?.loadedTrackID == id else { return }
                        do { search.lyrics.add(try await client.search(title: question.title, artist: question.artist, query: nil)); failures = 0 } catch { failures += 1 }
                    }
                    guard let self, !Task.isCancelled, self.isMissing(id), let found = search.lyrics.found(in: words) else { return }
                    self.takeHeardSong(found.record, shift: found.match.shift, how: "\(found.match.words) words in \(found.match.runs) places", for: id)
                }
                return true
            }
            asking?.cancel()
            if !Task.isCancelled, self.loadedTrackID == id { self.hearOutSpeech[id] = why }
        }
    }

    /// The lyrics a song without a name is compared with.
    @MainActor
    private final class HeardOut {
        var lyrics: HeardSongSearch
        init(names: [String], artist: String) { lyrics = HeardSongSearch(names: names, artist: artist) }
    }

    /// Why writing down the words ended, when it did.
    private var hearOutSpeech: [String: String] = [:]
    private static func heardOutKey(_ id: String) -> String { "heard-out-" + missKey(id) }

    /// The languages to try on a song nobody knows, the likeliest first: what its title is written in, then the Mac's own, then English.
    private static func languagesToHear(_ query: TrackQuery) -> [String] {
        var out: [String] = []
        func add(_ code: String?) { if let code, !out.contains(where: { $0.prefix(2) == code.prefix(2) }) { out.append(code) } }
        let title = AudioListening.language(of: [query.title, query.artist])
        if title != "en-US" { add(title) }
        for own in Locale.preferredLanguages.prefix(2) where ["zh", "ja", "ko"].contains(own.prefix(2)) {
            add(own.hasPrefix("zh") ? (own.contains("Hans") ? "zh-CN" : "zh-TW") : own.hasPrefix("ja") ? "ja-JP" : "ko-KR")
        }
        add("en-US")
        return Array(out.prefix(2))
    }

    /// Fetches lyrics the song could have: of songs with its name by whoever, and for a long video of the songs of whoever
    /// its title names, the best known first. Slowly: the database is free and run by volunteers.
    private func gather(into search: HeardOut, names: [String], query: TrackQuery, isMix: Bool, for id: String) async {
        let client = provider.client
        func ask(_ title: String?, _ artist: String?) async -> Bool {
            guard !Task.isCancelled, isMissing(id) else { return false }
            if let found = try? await client.search(title: title, artist: artist, query: nil) { search.lyrics.add(found) }
            return true
        }
        for name in names.prefix(4) { guard await ask(name, nil) else { return } }
        guard isMix else { return }
        // Whoever Apple has songs of under a name that stands in the title.
        let raw = browser.videoText(for: String(id.dropFirst("youtube:".count)))?.title ?? query.title
        var singers: [(name: String, songs: [String])] = []
        for name in AppleSongNames.possibleSingers(in: raw) where store.prefs.useAppleNames && singers.count < 2 {
            guard !Task.isCancelled, isMissing(id) else { return }
            let songs = await AppleSongNames().songs(by: name)
            if songs.count >= 8 { singers.append((name, songs)) }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        if singers.isEmpty, query.artist.count >= 2 { singers.append((query.artist, [])) }
        for singer in singers {
            guard await ask(nil, singer.name) else { return }
            for title in singer.songs.prefix(40) where !search.lyrics.has(title) {
                guard await ask(title, singer.name) else { return }
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
        EventLog.shared.note("lyrics: this video is compared with \(search.lyrics.timed.count) songs\(singers.isEmpty ? "" : ", also of " + singers.map(\.name).joined(separator: " and "))")
    }

    /// Which song this is has been heard.
    private func takeHeardSong(_ record: LRCLIBRecord, shift: Double?, how: String, for id: String) {
        guard isMissing(id), let snap = snapshot, snap.trackID == id else { return }
        autoLyrics.remove(id)
        captionLyrics.remove(id)
        readOutTask?.cancel()
        EventLog.shared.note("lyrics: heard that this is \"\(record.trackName ?? "")\" by \"\(record.artistName ?? "")\" (#\(record.id), by \(how)\(shift.map { String(format: ", %+.1f s", $0) } ?? ""))")
        hearOutNotes[id] = "found by listening: #\(record.id) by \(how)"
        hearingOutTrack = nil
        let name = [record.trackName, record.artistName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " - ")
        // One song of a long video: it gets a place of its own in it, and the rest is listened to when it is over.
        if id.hasPrefix("youtube:"), snap.duration >= TrackList.shortestVideo {
            let video = String(id.dropFirst("youtube:".count))
            guard let shift, let span = HeardSpan.of(record, shift: shift, videoLength: snap.duration) else { return }
            let song = browser.addHeardSong(span, to: video)
            cache.save(record.moved(by: shift - span.start), key: song)
            cache.save(record, key: Self.heardPickedKey(song))
            showToast(String(format: tr("Heard what this is: %@"), name), seconds: 4)
            return
        }
        let moved = record.moved(by: shift ?? 0)
        cache.save(moved, key: id)
        cache.save(moved, key: Self.heardPickedKey(id))
        cache.removeMiss(key: Self.missKey(id))
        pickedByEar.insert(id)
        listenAttempted.remove(id)
        apply(record: moved, trackID: id)
        showToast(String(format: tr("Heard what this is: %@"), name), seconds: 4)
    }

    /// Hardly any line was where its time says: another version of the song. They are where they were heard.
    private func takeWholeWords(_ heard: WordEar.Whole, plain: [LyricLine], mark: String, for id: String) {
        let clear = heard.lines.filter { $0.value.score > -7 }
        guard clear.count >= 8, clear.count * 2 >= plain.count - heard.absent.count else { return }
        var timing = SongTiming(fingerprint: mark, shift: 0, sureness: 1, words: HeardWords.merged(nil, with: clear))
        timing.absent = heard.absent.isEmpty ? nil : heard.absent
        // Lines that were not made out follow the ones around them.
        let moves = clear.compactMap { i, line in line.starts.first.map { $0 - plain[i].time } }.sorted()
        timing.shift = moves[moves.count / 2]
        guard ownTimeGivesWay(to: timing.shift, for: id) else { return }
        for i in plain.indices where clear[i] == nil {
            guard let near = clear.keys.min(by: { abs($0 - i) < abs($1 - i) }), let first = clear[near]?.starts.first else { continue }
            timing.moves[i] = first - plain[near].time - timing.shift
        }
        songTimings.keep(timing, for: id)
        EventLog.shared.note("lyrics timed to another version were put where they were heard (\(clear.count) of \(plain.count) lines, \(heard.absent.count) not sung in this one)")
        guard loadedTrackID == id, SongTiming.fingerprint(of: plainLines) == mark else { return }
        dropLengthGuess(for: id)
        autoOffsets[id] = nil
        heardOffsets[id] = abs(timing.shift) < 0.01 ? nil : timing.shift
        wordsPlaced.insert(id)
        restretchLines()
    }

    /// This version is sung slower or faster than the lyrics say, as a cover often is.
    private func takeSlope(_ found: WordEar.Shift, plain: [LyricLine], mark: String, for id: String) {
        let old = songTimings[id].flatMap { $0.fingerprint == mark ? $0 : nil }
        let timing = SongTiming.sloped(plain, found, words: old?.words)
        guard loadedTrackID == id, SongTiming.fingerprint(of: plainLines) == mark, ownTimeGivesWay(to: timing.shift, for: id) else { return }
        listenTask?.cancel()
        listenTask = nil
        holdingFirstLine.remove(id)
        if listeningTrack == id { listeningTrack = nil }
        songTimings.keep(timing, for: id)
        EventLog.shared.note(String(format: "lyrics lined up by the words: this version is sung %.1f%% %@, %+.2f s in the middle", abs(found.stretch - 1) * 100, found.stretch > 1 ? "slower" : "faster", timing.shift))
        dropLengthGuess(for: id)
        autoOffsets[id] = nil
        remembered.remove(id)
        heardOffsets[id] = abs(timing.shift) < 0.01 ? nil : timing.shift
        wordsPlaced.insert(id)
        listenNotes[id] = String(format: "lined up by the words, %.1f%% %@", abs(found.stretch - 1) * 100, found.stretch > 1 ? "slower" : "faster")
        restretchLines()
        showToast(tr("Lined up by listening"))
    }

    /// From this line on the song goes another way than the lyrics say: a scene in the middle of a video, a part cut out.
    private func takeDrift(from line: Int, by: Double, mark: String, for id: String) {
        guard loadedTrackID == id, (store.prefs.trackOffsets[id] ?? 0) == 0, SongTiming.fingerprint(of: plainLines) == mark else { return }
        let plain = plainLines
        guard line > 0, line < plain.count else { return }
        var timing = songTimings[id].flatMap { $0.fingerprint == mark ? $0 : nil } ?? SongTiming(fingerprint: mark, shift: movedByFinding(id), sureness: 0.99)
        for i in line..<plain.count {
            timing.moves[i] = (timing.moves[i] ?? 0) + by
            timing.words?[i] = nil
        }
        timing.savedAt = Date()
        songTimings.keep(timing, for: id)
        EventLog.shared.note(String(format: "lyrics: from line %ld on they come %+.2f s from where they were, by the words heard", line + 1, by))
        dropLengthGuess(for: id)
        autoOffsets[id] = nil
        heardOffsets[id] = abs(timing.shift) < 0.01 ? nil : timing.shift
        restretchLines()
        showToast(tr("Lined up by listening"))
    }

    /// How much later than their times this song's lines are shown, apart from the lead that is there for the eye.
    private func effectiveShift(for id: String) -> Double { movedByFinding(id) + (store.prefs.trackOffsets[id] ?? 0) }

    /// The words of these lines were heard. They are kept for the next time, and lines still to come that are sung again
    /// get their pace at once. The song may be over by now.
    private func takeWords(_ found: [Int: WordEar.Line], plain: [LyricLine], mark: String, for id: String) {
        guard (store.prefs.trackOffsets[id] ?? 0) == 0, store.prefs.listenToAlign || loadedTrackID == id else { return }
        let playing = loadedTrackID == id && SongTiming.fingerprint(of: plainLines) == mark
        var timing = songTimings[id].flatMap { $0.fingerprint == mark ? $0 : nil } ?? SongTiming(fingerprint: mark, shift: 0, sureness: 0)
        if playing {
            // The shift that is in use, wherever it came from: the next time only this is asked.
            var shift = movedByFinding(id)
            let more = HeardWords.shift(found, expected: SongTiming.expected(plain, timing: repair, shownLater: shift))
            // A guess from the video's length is only taken over once enough lines say so.
            if more == nil, autoOffsets[id] != nil { return }
            if let more {
                if abs(more) > 0.12 {
                    shift += more
                    EventLog.shared.note(String(format: "lyrics moved %+.2f s to where the words are heard", more))
                }
                dropLengthGuess(for: id)
                autoOffsets[id] = nil
                heardOffsets[id] = abs(shift) < 0.01 ? nil : shift
                wordsPlaced.insert(id)
            }
            timing.shift = shift
        } else if songTimings[id] == nil, autoOffsets[id] != nil || heardOffsets[id] != nil {
            return
        }
        timing.words = HeardWords.merged(timing.words, with: found)
        timing.savedAt = Date()
        songTimings.keep(timing, for: id)
        guard playing else { return }
        wordNotes[id] = "words heard in \(timing.words?.count ?? 0) of \(plain.count) lines"
        let note = listenNotes[id]
        let fresh = puttingRight(plain, for: id)
        // It was found just now, not remembered.
        remembered.remove(id)
        listenNotes[id] = note
        // Only the words change, so the line on the screen stays where it is.
        if fresh.count == lines.count { lines = fresh; itemsKey = nil; tick() } else { restretchLines() }
    }

    /// Most of the song was heard: what it says is kept for the next time, and a part that is missing or added is put
    /// right at once. Single lines wait for the next time, because the ones found are already over.
    private func takeWholeSong(_ timing: SongTiming, for id: String) {
        guard ownTimeGivesWay(to: timing.shift, for: id) else { return }
        let before = songTimings[id]
        var timing = timing
        if let before, before.fingerprint == timing.fingerprint {
            timing.words = before.words
            if wordsPlaced.contains(id), abs(before.shift - timing.shift) < 0.8 { timing.shift = before.shift }
        }
        // Where the words were heard to go another way says more than the pattern of the singing.
        if let before, before.fingerprint == timing.fingerprint, before.moves.values.contains(where: { abs($0) > 1.2 }) { return }
        // A break found once is not dropped because the song was heard less clearly this time.
        if let before, before.fingerprint == timing.fingerprint, before.part != nil, timing.part == nil, before.sureness >= timing.sureness { return }
        songTimings.keep(timing, for: id)
        if !timing.moves.isEmpty, before?.moves != timing.moves {
            EventLog.shared.note("lyrics: \(timing.moves.count) single lines will come at another moment the next time this song plays")
        }
        guard let part = timing.part, part != repair?.part else { return }
        EventLog.shared.note(String(format: "lyrics: this recording is another cut: from line %ld on they come %+.2f s from the lines before (%.0f%% sure)", part.resume + 1, part.later, timing.sureness * 100))
        listenTask?.cancel()
        listenTask = nil
        if listeningTrack == id { listeningTrack = nil }
        listenNotes[id] = String(format: "lined up by following the singing: %+.2f s, and %+.2f s more from line %ld on", timing.shift, part.later, part.resume + 1)
        dropLengthGuess(for: id)
        heardOffsets[id] = timing.shift == 0 ? nil : timing.shift
        restretchLines()
        showToast(tr("Lined up by listening"))
    }

    /// Whether what was heard may be used. A time the person set for the song stays when it is about where the song is; one
    /// that is plainly wrong goes, unless they set it after the song had been heard, and so against it.
    private func ownTimeGivesWay(to shift: Double, for id: String) -> Bool {
        let own = store.prefs.trackOffsets[id] ?? 0
        guard own != 0 else { return true }
        let set = effectiveShift(for: id)
        guard abs(set - shift) > 1.5, !store.prefs.ownTimesFinal.contains(id), store.prefs.trackScales[id] == nil else { return false }
        store.prefs.trackOffsets.removeValue(forKey: id)
        EventLog.shared.note(String(format: "the time set by hand for this song (%+.1f s) is not where it is sung (%+.1f s), so it was dropped", own, shift))
        showToast(tr("The time set for this song did not fit, so LyricBar lined it up by listening"), seconds: 4)
        return true
    }

    /// The person moves the lyrics of a song that was heard: they know better, and it stays that way.
    private func noteOwnTime(for id: String) {
        if (store.prefs.trackOffsets[id] ?? 0) != 0, heardOffsets[id] != nil || songTimings[id] != nil {
            store.prefs.ownTimesFinal.insert(id)
        } else {
            store.prefs.ownTimesFinal.remove(id)
        }
    }

    private func takeSinging(_ answer: SingingFinder.Answer, mark: String, for id: String) {
        // With the button the person asked for a check, and what is found comes on top of their time.
        if (store.prefs.trackOffsets[id] ?? 0) != 0, !forcedListening.contains(id), !ownTimeGivesWay(to: answer.shift, for: id) { return }
        // This settles it: what words could still be made out would say no better.
        listenTask?.cancel()
        listenTask = nil
        holdingFirstLine.remove(id)
        if listeningTrack == id { listeningTrack = nil }
        dropLengthGuess(for: id)
        listenFailures[id] = nil
        // Whatever else already moves this song is not counted twice.
        let already = (store.prefs.trackOffsets[id] ?? 0) + (store.prefs.youTubeAlign ? (autoOffsets[id] ?? 0) : 0)
        // The words say it more exactly.
        if wordsPlaced.contains(id), abs(answer.shift - already - (heardOffsets[id] ?? 0)) < 0.8 { return }
        let shift = abs(answer.shift) < SingingFinder.smallestShift ? 0 : answer.shift
        let changed = abs((heardOffsets[id] ?? 0) - (shift - already)) > 0.05
        heardOffsets[id] = abs(shift - already) < 0.01 ? nil : shift - already
        remembered.remove(id)
        // A shift on top of the person's own is only right together with it, so it is not kept.
        if already == 0 {
            var kept = SongTiming(fingerprint: mark, shift: shift, sureness: answer.sureness)
            if let old = songTimings[id], old.fingerprint == mark, old.part == nil {
                if abs(old.shift - shift) < 0.35 { kept = old } else { kept.words = old.words }
            }
            songTimings.keep(kept, for: id)
        }
        listenNotes[id] = String(format: "lined up by following the singing: %+.2f s, %.0f%% sure after %.0f s", answer.shift, answer.sureness * 100, answer.heard)
        // Heard words stay where they are in the song, whatever the shift.
        if changed, repair?.words?.isEmpty == false { restretchLines() }
        if changed || shift == 0 {
            EventLog.shared.note(String(format: "lyrics lined up by following the singing: %+.2f s (%.0f%% sure after %.0f s)%@", answer.shift, answer.sureness * 100, answer.heard, shift == 0 ? ", left as they are" : ""))
            // Most songs already fit, and saying so on each of them would only be in the way.
            if shift != 0 { showToast(tr("Lined up by listening")) }
        }
        objectWillChange.send()
        tick()
    }

    /// Takes what listening found: moves the lyrics, says they already fit, or says why it could not tell.
    private func finishListening(_ outcome: AudioListener.Outcome, for id: String, firstLine: Bool) {
        holdingFirstLine.remove(id)
        var outcome = outcome
        // Words that say one thing while the singing itself points somewhere else were misheard.
        if case .move(let found) = outcome, let sung = singingAnswers[id], sung.sureness > 0.6, abs(sung.shift - found.offset) > 1.5 {
            outcome = .nothing(String(format: "the words heard say %+.1f s, but the singing says %+.1f s", found.offset, sung.shift))
        }
        switch outcome {
        case .move(let found):
            let shift = String(format: "%+.1f s", found.offset)
            // What was heard replaces a guess made from the video's length, which it measures better.
            dropLengthGuess(for: id)
            // What was heard is how far the words are from the lyrics' own times; whatever else is already
            // moving this song (a time the person set, the video's captions) is not counted twice.
            let already = (store.prefs.trackOffsets[id] ?? 0) + (store.prefs.youTubeAlign ? (autoOffsets[id] ?? 0) : 0)
            heardOffsets[id] = found.offset - already
            if firstLine {
                listenNotes[id] = String(format: "lined up by hearing the first line: lines moved %@ (%ld of the first %ld lines heard)", shift, found.agreeing, found.tested)
                EventLog.shared.note("lyrics lined up by hearing the first line: \(shift) (\(found.agreeing) of the first \(found.tested) lines)")
                showToast(tr("Lined up by hearing the first line"))
            } else {
                listenNotes[id] = "lined up by listening: lines moved \(shift) (\(found.agreeing) of \(found.tested) lines agree)"
                EventLog.shared.note("lyrics lined up by listening to the music: \(shift) (\(found.agreeing) of \(found.tested) lines)")
                showToast(tr("Lined up by listening"))
            }
        case .fits(let found):
            dropLengthGuess(for: id)
            showToast(tr("Checked by listening: the lyrics already fit"))
            listenNotes[id] = String(format: "already lined up with what was heard (%+.1f s apart, %ld of %ld lines agree)", found.offset, found.agreeing, found.tested)
        case .nothing(let why):
            listenFailures[id] = why
            listenNotes[id] = firstLine ? "did not hear the first line: \(why)" : "not lined up by listening: \(why)"
            EventLog.shared.note(firstLine ? "listening for the first line did not line the lyrics up: \(why)" : "listening to the music did not line the lyrics up: \(why)")
            let language = AudioListening.language(of: lines.map(\.text))
            if let language, !AudioListener.canHear(language) {
                // Said once for each language: it is one thing to add, and then every song in it can be lined up.
                if toldToAdd.insert(String(language.prefix(2))).inserted {
                    let name = AudioListener.languages().first { $0.code.prefix(2) == language.prefix(2) }?.name ?? language
                    showToast(String(format: tr("Your Mac can't listen in %@ yet. Settings, Lyrics shows how to add it."), name), seconds: 5)
                }
            } else if firstLine {
                showToast(tr("Could not hear the first line; the lyrics follow their own timing"), seconds: 3)
            }
        }
        if listeningTrack == id { listeningTrack = nil }
        objectWillChange.send()
        tick()
    }

    /// A video whose lyrics are the studio recording's, timed to a recording that is not this video: how
    /// long the recording is (0 when not known) and how much longer the video is.
    private struct StudioGuess {
        var studioLength: Double
        var extra: Double
        /// How much faster (below 1) or slower (above 1) the video plays than the recording, when the lyrics' times
        /// were multiplied by it; 0 when they were not.
        var speed: Double = 0
    }
    private var studioGuesses: [String: StudioGuess] = [:]
    private var guessDismissed = Set<String>()

    /// Notes that a video's lyrics follow the studio recording, and moves them by how much longer the video is
    /// (the extra time is mostly at the start: an intro, a scene), as a guess the person can correct with Resync.
    /// With the person's own time for the video, or with the option to line lyrics up turned off, nothing is moved.
    private func setStudioGuess(_ id: String, estimate: StudioTiming.Estimate?, studioOnly: Bool, speed: Double = 0) {
        guard estimate != nil || studioOnly else {
            studioGuesses[id] = nil
            return
        }
        let guess = StudioGuess(studioLength: estimate?.studioLength ?? 0, extra: estimate?.extra ?? 0, speed: speed)
        studioGuesses[id] = guess
        let videoLength = snapshot?.duration ?? 0
        if speed > 0 {
            alignNotes[id] = String(format: "the title says the speed was changed: the studio recording's lyrics (%.0f s) were stretched by %.3f to fit this %.0f s version, as a guess", guess.studioLength, speed, videoLength)
        } else if guess.extra >= StudioTiming.minimumExtra, store.prefs.youTubeAlign, (store.prefs.trackOffsets[id] ?? 0) == 0 {
            autoOffsets[id] = guess.extra
            alignNotes[id] = "studio timing, moved \(Int(guess.extra)) s later as a guess: the video is \(Int(videoLength)) s, the recording \(Int(guess.studioLength)) s"
        } else if guess.extra >= StudioTiming.minimumExtra {
            alignNotes[id] = "studio timing, not moved (\(store.prefs.youTubeAlign ? "you set a time for this video" : "lining up is off")): the video is \(Int(videoLength)) s, the recording \(Int(guess.studioLength)) s"
        } else {
            alignNotes[id] = "studio timing, not moved: the video is \(Int(videoLength)) s and may not follow the recording"
        }
        objectWillChange.send()
        tick()
    }

    private static func speedLine(_ studioLength: Double, _ factor: Double) -> String {
        String(format: "Speed: the title says the speed was changed; the studio recording's lyrics (%.0f s) were stretched by %.3f to fit this one, so the timing is a guess", studioLength, factor)
    }

    private func startAlignment(for id: String) {
        guard store.prefs.youTubeAlign, !alignAttempted.contains(id), !captionLyrics.contains(id) else { return }
        guard (store.prefs.trackOffsets[id] ?? 0) == 0 else {
            alignNotes[id] = "not checked: you set a time for this video yourself"
            return
        }
        guard !remembered.contains(id) else {
            alignNotes[id] = "not checked: its timing is remembered from hearing it before"
            return
        }
        alignAttempted.insert(id)
        let videoID = String(id.dropFirst("youtube:".count))
        alignTask?.cancel()
        alignTask = Task { [weak self] in
            guard let self else { return }
            self.browser.requestAlignmentCaptions(for: videoID)
            var outcome = self.browser.alignmentOutcome(for: videoID)
            var waited = 0.0
            while outcome == .pending, waited < 24 {
                try? await Task.sleep(nanoseconds: 300_000_000)
                waited += 0.3
                guard !Task.isCancelled, self.loadedTrackID == id else { return }
                outcome = self.browser.alignmentOutcome(for: videoID)
            }
            guard !Task.isCancelled, self.loadedTrackID == id else { return }
            switch outcome {
            case .ready(let json):
                let words = YouTubeCaptions.words(json3: json)
                let source = self.lines.map { (time: $0.time, text: $0.text) }
                // A live clip or a cover can start anywhere in the song, so it gets a wider search.
                let performance = YouTubeTitle.isPerformance(self.browser.videoText(for: videoID)?.title ?? "")
                guard let estimate = LyricAlignment.estimate(
                    lines: source, words: words, range: performance ? LyricAlignment.performanceRange : LyricAlignment.range
                ) else {
                    self.alignNotes[id] = "the video's automatic captions (\(words.count) words) did not match enough lyric lines to tell"
                    return
                }
                let shift = String(format: "%+.1f s", estimate.offset)
                let agree = "\(estimate.agreeing) of \(estimate.tested) lines agree"
                if estimate.isWorthApplying {
                    self.studioGuesses[id] = nil
                    self.autoOffsets[id] = estimate.offset
                    self.heardOffsets[id] = nil
                    self.alignNotes[id] = "lined up with the video's captions: lines moved \(shift) (\(agree))"
                    EventLog.shared.note("lyrics lined up with the video's captions: \(shift) (\(agree))")
                    self.objectWillChange.send()
                    self.tick()
                } else {
                    // The captions say the lyrics already fit, so a guess from the video's length was wrong.
                    if self.studioGuesses[id] != nil {
                        self.studioGuesses[id] = nil
                        self.autoOffsets[id] = nil
                        self.objectWillChange.send()
                        self.tick()
                    }
                    self.alignNotes[id] = "already lined up with the video's captions (\(shift) apart, \(agree))"
                }
            case .unavailable(let why):
                self.alignNotes[id] = "not lined up: \(why)"
            case .pending:
                self.alignNotes[id] = "not lined up: the captions were still downloading after 24 s"
            }
        }
    }

    // MARK: Versions of the lyrics

    /// Mandarin or Cantonese, when the song's title or the video says which. Nothing here hears
    /// the audio, so with nothing said the first copy found stands and the person can switch.
    private func wantedVariety(for id: String, query: TrackQuery) -> ChineseVariety? {
        if let said = LyricsVersions.stated(in: query.title + " " + query.album) { return said }
        guard id.hasPrefix("youtube:") else { return nil }
        let videoID = String(id.dropFirst("youtube:".count))
        if let text = browser.videoText(for: videoID), let said = LyricsVersions.stated(in: text.title + " " + text.channel) { return said }
        if let spoken = browser.spokenLanguage(for: videoID) { return LyricsVersions.variety(ofSpokenCaptionLanguage: spoken) }
        return nil
    }

    /// Every distinct version of the lyrics for the song playing, the one in use first.
    func otherVersions() async -> [LyricsVersions.Version] {
        guard let record = currentRecord, let snap = snapshot else { return [] }
        let query = TrackQuery(title: snap.title, artist: YouTubeTitle.cleanChannel(snap.artist), album: snap.album, duration: snap.duration).cleaned()
        var names = LyricsVersions.searchNames(for: query.title)
        for name in LyricsVersions.searchNames(for: record.trackName ?? "") where !names.contains(name) { names.append(name) }
        var pool: [LRCLIBRecord] = []
        for name in names.prefix(8) {
            if let found = try? await provider.client.search(title: name, artist: nil, query: nil) { pool += found }
        }
        return LyricsVersions.versions(of: record, among: pool, duration: snap.duration)
    }

    /// Switches to the next version of the lyrics (Mandarin to Cantonese and back, say). The
    /// choice is kept for this song like any pick by hand.
    func tryAnotherVersion() async {
        guard !demoMode, let record = currentRecord, let id = loadedTrackID else { return }
        let versions = await otherVersions()
        guard id == loadedTrackID, let next = LyricsVersions.next(after: record, in: versions) else {
            showToast(tr("No other version of these lyrics was found"))
            return
        }
        applyManual(record: next.record)
        showToast(String(format: tr("Other version: %@"), next.firstLine))
        EventLog.shared.note("lyrics: switched to another version (#\(next.record.id), \(versions.count) exist)")
    }

    /// The user picked a different match in the manual search window.
    func applyManual(record: LRCLIBRecord) {
        guard let id = loadedTrackID else { return }
        forgetAlignment(for: id)
        cache.remove(key: Self.studioTimedKey(id))
        cache.remove(key: Self.speedScaledKey(id))
        cache.save(record, key: id)
        cache.save(record, key: Self.handPickedKey(id))
        cache.remove(key: Self.heardPickedKey(id))
        cache.removeMiss(key: Self.missKey(id))
        apply(record: record, trackID: id)
    }

    /// Lyrics from a file the person chose, used for the song playing. False when the file
    /// holds no words or nothing is playing.
    func importLyrics(fileText: String) -> Bool {
        guard !demoMode, let snap = snapshot,
              let record = LyricsImport.record(
                fromFile: fileText, title: snap.title, artist: snap.artist, album: snap.album, duration: snap.duration
              ) else { return false }
        applyManual(record: record)
        showToast(tr("Lyrics imported"))
        return true
    }

    /// Lyrics the person timed themselves in the sync editor, used for the song playing.
    func applySelfTimed(lrcText: String) -> Bool {
        guard !demoMode, let snap = snapshot,
              let record = LyricsImport.record(
                fromFile: lrcText, title: snap.title, artist: snap.artist, album: snap.album, duration: snap.duration
              ) else { return false }
        applyManual(record: record)
        showToast(tr("Your timing is saved"))
        EventLog.shared.note("lyrics: timed by hand (\(lines.count) lines)")
        return true
    }

    /// Raised whenever the way copies are compared, chosen or given word timing gets better. The notes that
    /// a song was "already checked" carry it, so a song saved and checked by an older version is checked
    /// once more by this one (before this, such a song kept the answer of the version that first saw it:
    /// line timing only, or a guess, for good).
    private static let checksVersion = "v6"

    /// Where the note that a song's copies were compared on timing is kept.
    private static func timingCheckedKey(_ trackID: String) -> String { "timing-checked-" + checksVersion + "-" + trackID }
    /// Where the note that a word-timed copy was looked for is kept.
    /// One key for each set of sources, so turning another one on asks about the songs again.
    /// Where the note is kept that a video's copy was already tried for word timing moved onto the video.
    private static func shiftedCheckedKey(_ trackID: String) -> String { "words-shifted-" + checksVersion + "-" + trackID }

    private static func wordsCheckedKey(_ trackID: String, sources: [any FallbackLyricsSource]) -> String {
        "words-checked-" + checksVersion + "-" + trackID + (sources.count > 1 ? "-" + sources.map(\.name).joined(separator: "+") : "")
    }

    /// Where "no lyrics found" is remembered. Every version finds more than the one before, so a miss an older one saved
    /// is not trusted: the song is looked up again once.
    static func missKey(_ id: String) -> String { id + "#" + appVersion }

    private static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    /// Where the note that a match was picked by hand is kept.
    private static func heardPickedKey(_ trackID: String) -> String { "heard-picked-" + trackID }
    private static func handPickedKey(_ trackID: String) -> String { "hand-picked-" + trackID }

    /// Where the note is kept that a video's lyrics are the studio recording's (the copy's length is that recording's).
    private static func studioTimedKey(_ trackID: String) -> String { "studio-timed-" + trackID }
    /// Present when the saved copy's times were multiplied by a change of speed (sped up, slowed).
    private static func speedScaledKey(_ trackID: String) -> String { "speed-scaled-" + trackID }
    /// Where the note is kept that a video's saved copy was already compared with the song's other copies for this.
    private static func studioCheckedKey(_ trackID: String) -> String { "studio-checked-" + checksVersion + "-" + trackID }

    /// The copy with the studio recording's length written on it, saved as the note that the video is longer.
    private static func studioFlag(_ record: LRCLIBRecord, studioLength: Double) -> LRCLIBRecord {
        LRCLIBRecord(id: record.id, trackName: record.trackName, artistName: record.artistName, albumName: record.albumName,
                     duration: studioLength, instrumental: record.instrumental, plainLyrics: record.plainLyrics, syncedLyrics: record.syncedLyrics)
    }

    /// A short message on the floating lyrics, for actions that have no window of their own.
    func announce(_ message: String) { showToast(message) }

    /// Forget what is saved for the song playing and look for its lyrics again.
    func reloadLyrics() {
        guard !demoMode else { return }
        monitor.refreshNow()
        guard let snap = snapshot else {
            showToast(tr("Nothing playing"))
            return
        }
        if let id = loadedTrackID {
            forgetAlignment(for: id)
            browser.forgetHeardSongs(id)
            cache.remove(key: id)
            cache.remove(key: Self.handPickedKey(id))
            cache.remove(key: Self.heardPickedKey(id))
            pickedByEar.remove(id)
            cache.remove(key: Self.studioTimedKey(id))
            cache.remove(key: Self.speedScaledKey(id))
            cache.remove(key: Self.studioCheckedKey(id))
            cache.removeMiss(key: Self.missKey(id))
            cache.removeMiss(key: Self.heardOutKey(id))
        }
        cache.remove(key: snap.trackID)
        cache.remove(key: Self.handPickedKey(snap.trackID))
        cache.remove(key: Self.timingCheckedKey(snap.trackID))
        cache.removeMiss(key: Self.missKey(snap.trackID))
        showToast(tr("Reloading lyrics…"))
        showNotice(for: 4)      // so "Loading lyrics…" is seen even when empty windows hide
        loadLyrics(for: snap)
        objectWillChange.send()
    }

    /// True while the song playing has lyrics, but no window or top bar line is set up to
    /// show them. People read that as "LyricBar isn't working", so Settings says it out loud.
    var lyricsWaitingForADisplay: Bool {
        let p = store.prefs
        guard !demoMode, !frontAppHidden, hasLyrics, let snap = snapshot, snap.isPlaying else { return false }
        if topBarActive || shouldShowOverlay(prefs: p) { return false }
        return true
    }

    func clearCache() {
        cache.clear()
        browser.forgetHeardSongs()
    }

    // MARK: Timing

    /// How far to shift the clock the lyrics follow: positive shows lines later. The lead
    /// pulls every line a little earlier, on top of the offsets people set themselves.
    func effectiveOffset(for trackID: String) -> Double {
        // The shift found by lining the lyrics up with a video's captions comes on top of what the person set.
        let track = (store.prefs.trackOffsets[trackID] ?? 0) + (store.prefs.youTubeAlign ? (autoOffsets[trackID] ?? 0) : 0)
            + (heardOffsets[trackID] ?? 0)
        return LyricSync.offset(global: store.prefs.globalOffset, track: track, lead: store.prefs.lyricLead)
    }

    var currentTrackOffset: Double {
        guard let id = snapshot?.trackID else { return 0 }
        return store.prefs.trackOffsets[id] ?? 0
    }

    /// This song's own stretch (1 when it has none).
    var currentTrackStretch: Double {
        guard let id = snapshot?.trackID else { return 1 }
        return store.prefs.trackScales[id] ?? 1
    }

    /// Shift this song's lyrics earlier (negative) or later (positive).
    func nudgeOffset(by delta: Double) {
        guard let id = snapshot?.trackID, !demoMode else { return }
        let updated = (((store.prefs.trackOffsets[id] ?? 0) + delta) * 10).rounded() / 10
        if abs(updated) < 0.05 {
            store.prefs.trackOffsets.removeValue(forKey: id)
        } else {
            store.prefs.trackOffsets[id] = updated
        }
        noteOwnTime(for: id)
        showToast(String(format: tr("Lyrics offset %+.1f s"), updated))
    }

    // MARK: Resync

    /// How long a person takes to hear a line start and click it. The lines are lined up that much
    /// earlier than the click, so a click made right as a line starts lands on the start.
    static let resyncReaction = 0.25

    private var resyncTask: Task<Void, Never>?

    /// True when there are lyrics with real timing to line up.
    var canResync: Bool { !demoMode && status == .synced && snapshot != nil }

    /// Starts listening for the click that says which line is being sung. It stops by itself.
    func beginResync() {
        guard canResync else {
            showToast(tr("Resync needs lyrics with timing"))
            return
        }
        // The player's own clock is read again first, so the lining up starts from where it really is.
        rereadClock()
        resyncPicking = true
        resyncTask?.cancel()
        resyncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled else { return }
            self?.resyncPicking = false
        }
    }

    func cancelResync() {
        resyncTask?.cancel()
        resyncPicking = false
    }

    /// Asks the player what time it is now, without waiting for the next look.
    func rereadClock() {
        if followsBrowserVideo { browser.refreshNow() } else { monitor.refreshNow() }
    }

    /// The first click of a resync, kept until the second one (or fifteen minutes, or another song).
    private var resyncAnchor: (trackID: String, rawTime: Double, player: Double, at: Double)?

    /// True when the next click is the second of a pair: the song already has a first click to compare with.
    var resyncIsSecondClick: Bool {
        guard let anchor = resyncAnchor, let snap = snapshot else { return false }
        return anchor.trackID == snap.trackID && ProcessInfo.processInfo.systemUptime - anchor.at < 900
    }

    /// The song is at its line `index` right now: shifts this song's timing so the lyrics say so.
    /// A second click further into the same song also stretches the timing, which is what a
    /// lyrics copy made for another cut of the song needs: right at one end and off at the other.
    func alignLine(_ index: Int) {
        defer { cancelResync() }
        guard canResync, lines.indices.contains(index), let snap = snapshot else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let player = snap.position(at: now)
        let rawTime = repair == nil && rawLines.indices.contains(index) ? rawLines[index].time : lines[index].time
        let trackShift = store.prefs.trackOffsets[snap.trackID] ?? 0
        let totalShift = effectiveOffset(for: snap.trackID)
        var disagreed = false

        if repair == nil, resyncIsSecondClick, let anchor = resyncAnchor {
            let fit = LyricSync.fit(
                first: (line: anchor.rawTime, player: anchor.player),
                second: (line: rawTime, player: player),
                reaction: Self.resyncReaction,
                others: totalShift - trackShift
            )
            if let fit {
                if abs(fit.track) < 0.05 { store.prefs.trackOffsets.removeValue(forKey: snap.trackID) } else { store.prefs.trackOffsets[snap.trackID] = fit.track }
                if fit.stretch == 1 { store.prefs.trackScales.removeValue(forKey: snap.trackID) } else { store.prefs.trackScales[snap.trackID] = fit.stretch }
                noteOwnTime(for: snap.trackID)
                restretchLines()
                resyncAnchor = nil
                let length = snap.duration > 0 ? snap.duration : (rawLines.last?.time ?? 0)
                let drift = (fit.stretch - 1) * length
                EventLog.shared.note(String(format: "resync: two lines lined up, this song's shift is %+.2f s and its stretch %.4f (%+.1f s by the end)", fit.track, fit.stretch, drift))
                showToast(String(format: tr("Lyrics stretched to fit (%+.1f s by the end)"), drift), seconds: 3)
                return
            }
            // Far enough apart to tell, but the two clicks do not agree about one steady drift.
            disagreed = abs(rawTime - anchor.rawTime) >= 10 && abs(player - anchor.player) >= 10
        }

        // Lines show when (player time - total shift) reaches their time, so the shift that puts
        // this line at the player's time now is their difference.
        let updated = LyricSync.shiftToLineUp(
            lineTime: lines[index].time,
            playerTime: player,
            reaction: Self.resyncReaction,
            trackShift: trackShift,
            totalShift: totalShift
        )
        if let updated {
            store.prefs.trackOffsets[snap.trackID] = updated
        } else {
            store.prefs.trackOffsets.removeValue(forKey: snap.trackID)
        }
        noteOwnTime(for: snap.trackID)
        resyncAnchor = (snap.trackID, rawTime, player, now)
        EventLog.shared.note(String(format: "resync: line %d lined up with the player, this song's shift is now %+.2f s", index + 1, updated ?? 0))
        if disagreed {
            showToast(tr("Those two lines don't fit one steady drift, so only this one was lined up"), seconds: 4)
        } else {
            showToast(String(format: tr("Lyrics lined up (%+.1f s). Still drifting later? Resync again further in."), updated ?? 0), seconds: 4)
        }
    }

    // MARK: Music video intros

    private var introDismissed: Set<String> = []

    /// Seconds the lyrics may be early because the video starts with something the song does not
    /// have (an intro, a skit): the lyrics end that long before the video does. Only a suggestion,
    /// and only for a video nothing has lined up: no shift of the person's own, and the captions
    /// did not already say the lyrics fit.
    var introSuggestion: Int? {
        guard !demoMode, status == .synced, let snap = snapshot, snap.trackID.hasPrefix("youtube:"),
              !introDismissed.contains(snap.trackID),
              (store.prefs.trackOffsets[snap.trackID] ?? 0) == 0,
              autoOffsets[snap.trackID] == nil, heardOffsets[snap.trackID] == nil,
              !(listenNotes[snap.trackID]?.hasPrefix("already lined up") ?? false),
              !(listenNotes[snap.trackID]?.hasPrefix("lined up by following") ?? false),
              !(alignNotes[snap.trackID]?.hasPrefix("already lined up") ?? false) else { return nil }
        // Hearing the song settles it, and many songs simply end with music.
        if #available(macOS 14.2, *), store.prefs.listenToAlign, studioGuesses[snap.trackID] == nil { return nil }
        // The recording's length, when it is known, says how much longer the video is; the lyrics' end only guesses.
        if let guess = studioGuesses[snap.trackID] {
            return guess.extra >= StudioTiming.minimumExtra ? Int(guess.extra.rounded()) : nil
        }
        return LyricSync.introGuess(lines: lines, duration: snap.duration)
    }

    /// For a video whose lyrics are the studio recording's: what the lyrics were moved by, for the note that
    /// says the timing is a guess. Nil once the person has their own time for the video, or says "Not now".
    var approximateTiming: (moved: Int, studioLength: Int, speed: Double)? {
        guard !demoMode, status == .synced, let snap = snapshot, let guess = studioGuesses[snap.trackID],
              !guessDismissed.contains(snap.trackID), (store.prefs.trackOffsets[snap.trackID] ?? 0) == 0 else { return nil }
        let moved = store.prefs.youTubeAlign ? Int((autoOffsets[snap.trackID] ?? 0).rounded()) : 0
        return (moved, Int(guess.studioLength.rounded()), guess.speed)
    }

    func dismissApproximateTiming() {
        guard let id = snapshot?.trackID else { return }
        guessDismissed.insert(id)
        objectWillChange.send()
    }

    /// Starts the lyrics later by what `introSuggestion` found.
    func applyIntroSuggestion() {
        guard let seconds = introSuggestion, let id = snapshot?.trackID else { return }
        store.prefs.trackOffsets[id] = Double(seconds)
        resyncAnchor = nil
        EventLog.shared.note("video intro: lyrics moved \(seconds) s later, because they end \(seconds) s before the video does")
        showToast(String(format: tr("Lyrics now start %ld s into the video. Fine-tune with Resync."), seconds), seconds: 4)
    }

    func dismissIntroSuggestion() {
        guard let id = snapshot?.trackID else { return }
        introDismissed.insert(id)
        objectWillChange.send()
    }

    /// For the self-test, where nothing can be heard: as if the singing had said this.
    func hearSingingForTesting(_ shift: Double) {
        guard let id = snapshot?.trackID else { return }
        takeSinging(SingingFinder.Answer(shift: shift, sureness: 0.99, heard: 90), mark: SongTiming.fingerprint(of: plainLines), for: id)
    }

    /// For the self-test: a cover to draw without looking one up.
    func setArtworkForTesting(_ image: NSImage?) { artwork = image }

    /// True while a long video split into songs is playing: "A Song Starts Here Now" has something to move.
    var canMarkSongStart: Bool { !demoMode && snapshot?.trackID.hasPrefix("ytchapter:") == true }

    /// The person says a song of a split video starts now: the nearest start in the list moves here.
    func markSongStartHere() {
        showToast(browser.markSongStart() ?? tr("No song start is close enough to move"))
    }

    func resetTrackOffset() {
        guard let id = snapshot?.trackID else { return }
        store.prefs.trackOffsets.removeValue(forKey: id)
        store.prefs.trackScales.removeValue(forKey: id)
        store.prefs.ownTimesFinal.remove(id)
        forgetSongTiming()
        resyncAnchor = nil
        showToast(tr("Lyrics offset reset"))
    }

    /// Takes back what listening found for this song, now and for the next time.
    func forgetSongTiming() {
        guard let id = snapshot?.trackID else { return }
        // What is being heard right now would only find the same again.
        singingTask?.cancel()
        songTimings.forget(id)
        wordNotes[id] = nil
        wordsPlaced.remove(id)
        remembered.remove(id)
        heardOffsets[id] = nil
        restretchLines()
    }

    var linesAreRepaired: Bool { repair != nil }

    /// Whether something remembered or just found is moving this song's lines.
    var songIsPutRight: Bool { snapshot.map { heardOffsets[$0.trackID] != nil } == true || repair != nil }

    /// How far this song's lines are moved, by the person and by listening together.
    func wholeShift(for id: String) -> Double { (store.prefs.trackOffsets[id] ?? 0) + (heardOffsets[id] ?? 0) }

    /// Puts the lines back from the lyrics source's own timing with this song's stretch on them.
    private func restretchLines() {
        guard status == .synced, !rawLines.isEmpty, let id = snapshot?.trackID else { return }
        lines = puttingRight(LyricSync.stretched(rawLines, by: store.prefs.trackScales[id] ?? 1), for: id)
        currentIndex = nil
        clearItems()
        tick()
    }

    private func showToast(_ message: String, seconds: Double = 1.5) {
        toast = message
        // Toasts come and go in a second or two. Say them out loud when VoiceOver is on.
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ]
        )
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    /// What `items` was made from, so it is made again only when that changes. The lines
    /// clear it whenever they are replaced.
    private struct ItemsKey: Equatable {
        var duration: Int
        var withBreaks: Bool
    }
    private var itemsKey: ItemsKey?

    private func clearItems() {
        itemsKey = nil
        if !items.isEmpty { items = [] }
        if itemIndex != nil { itemIndex = nil }
    }

    /// Keeps the list of lines and notes up to date and finds the one being shown at `position`.
    private func updateItems(position: TimeInterval, duration: TimeInterval) {
        // A note worked out from the timing is only as good as the timing: not for lyrics spread evenly.
        let key = ItemsKey(duration: duration.isFinite ? Int(duration.rounded()) : 0, withBreaks: store.prefs.showNoteForGaps && status == .synced)
        if key != itemsKey {
            itemsKey = key
            items = LyricItems.make(lines: lines, duration: duration.isFinite && duration > 0 ? duration : nil, withBreaks: key.withBreaks)
        }
        let at = LyricItems.index(in: items, at: position)
        if at != itemIndex { itemIndex = at }
    }

    @objc private func tick() {
        let clock = ProcessInfo.processInfo.systemUptime
        if noticeExpiryPending, clock >= noticeUntil {
            noticeExpiryPending = false
            objectWillChange.send()     // lets the window re-check whether to hide
        }
        guard var snap = snapshot else {
            if currentIndex != nil { currentIndex = nil }
            clearItems()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime

        if demoMode, now - snap.sampledAt > 26 {
            snap = Self.demoSnapshot(at: now)
            snapshot = snap
        }
        guard !lines.isEmpty else {
            if currentIndex != nil { currentIndex = nil }
            clearItems()
            return
        }
        // Until the first line has been heard, nothing is shown as sung (the song is taken to be before its first line).
        let held = holdingFirstLine.contains(snap.trackID) && snap.position(at: now) < (holdLimits[snap.trackID] ?? .infinity)
        let position = held ? -1000 : snap.position(at: now) - effectiveOffset(for: snap.trackID)
        updateItems(position: position, duration: snap.duration)
        let index = LyricSync.currentIndex(in: lines, at: position)
        if index != currentIndex {
            currentIndex = index
            lastIndexChangeAt = now
            stuckReportedFor = nil
        } else if !snap.isPlaying || demoMode {
            lastIndexChangeAt = now
        } else if let i = index, stuckReportedFor != i,
                  let limit = LyricSync.stuckAfter(index: i, in: lines), now - lastIndexChangeAt > limit {
            // By the lyrics' own timing this line should be gone by now: the position this app
            // counts from is not moving the way the music is. Write it down for the diagnostics
            // and ask the player where it is.
            stuckReportedFor = i
            EventLog.shared.note(String(format: "line %ld of %ld has been up for %.0f s but its timing says %.0f s: position %.1f s, last read of the player %.1f s ago",
                                        i + 1, lines.count, now - lastIndexChangeAt, limit - 10, position, now - snap.sampledAt))
            monitor.refreshNow()
        }
    }

    // MARK: Album art

    /// The full-screen view uses the cover for its colours even where the floating window's
    /// own album art switch is off. It asks for the cover while it is open.
    func setArtworkWanted(_ wanted: Bool) {
        guard wanted != artworkWanted else { return }
        artworkWanted = wanted
        refreshArtwork()
    }

    private func refreshArtwork() {
        guard store.prefs.showAlbumArt || store.prefs.shows(.island) || artworkWanted || panelWantsArtwork || songPageWantsArtwork else {
            if artwork != nil { artwork = nil }
            artworkURL = nil
            return
        }
        guard let url = snapshot?.artworkURL, url != artworkURL else { return }
        artworkURL = url
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            guard let result = try? await URLSession.shared.data(from: url), !Task.isCancelled else { return }
            if let image = NSImage(data: result.0) {
                self?.artwork = image
            }
        }
    }

    // MARK: Demo mode (lets people tune the look without Spotify)

    func setDemo(_ on: Bool) {
        guard on != demoMode else { return }
        demoMode = on
        if on {
            fetchTask?.cancel()
            lines = DemoLyrics.lines
            status = .synced
            currentIndex = nil
            clearItems()
            artwork = nil
            snapshot = Self.demoSnapshot(at: ProcessInfo.processInfo.systemUptime)
        } else {
            resetLyrics()
            handleMonitorSnapshot(chosenSnapshot())
        }
    }

    private static func demoSnapshot(at uptime: TimeInterval) -> PlaybackSnapshot {
        PlaybackSnapshot(
            trackID: "demo", title: "Demo Song", artist: "LyricBar", album: "", duration: 24,
            artworkURL: nil, isPlaying: true, position: 0, sampledAt: uptime
        )
    }
}

/// How fast browser videos are meant to play, as the page reader is told.
private struct SpeedSetting: Equatable {
    var rate: Double
    var pitch: Bool
}
