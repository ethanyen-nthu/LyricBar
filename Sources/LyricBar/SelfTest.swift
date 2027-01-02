// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import AVFoundation
import JavaScriptCore
import SwiftUI
import LyricBarCore

/// Runs the real app through its features without a person at the screen, then writes a
/// pass/fail report and quits. Started with `LyricBar --self-test <report.md>`; CI uses it, and
/// it is not reachable from the interface.
///
/// What it cannot do: play music. There is no Spotify or Music on the CI machine, so reading the
/// player, following a song, the macOS permission prompt and Apple Music's equalizer are not
/// covered. Everything that happens once a song is known (lyrics, timing, every window, the
/// menu, the settings) is, using the built-in demo song, and lyrics are looked up for real.
@MainActor
final class SelfTestRunner {
    enum Outcome {
        case pass(String)
        case fail(String)
        case skip(String)

        var label: String {
            switch self {
            case .pass: return "PASS"
            case .fail: return "FAIL"
            case .skip: return "SKIP"
            }
        }

        var detail: String {
            switch self {
            case .pass(let text), .fail(let text), .skip(let text): return text
            }
        }
    }

    private struct Row {
        let area: String
        let name: String
        let outcome: Outcome
    }

    private let app: AppDelegate
    private let reportURL: URL
    private var rows: [Row] = []
    private var notes: [String] = []

    init(app: AppDelegate, reportURL: URL) {
        self.app = app
        self.reportURL = reportURL
    }

    private var store: PreferencesStore { app.store }
    private var controller: LyricsController { app.controller }

    func run() async {
        let started = Date()
        notes.append("macOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(NSScreen.screens.count) screen(s)")

        if ProcessInfo.processInfo.environment["LYRICBAR_ONLY_WORK"] == "1" {
            store.prefs.listenToAlign = false
            await check("Work", "how much of a processor LyricBar needs") { await self.work(seconds: 20) }
            return finish(took: Date().timeIntervalSince(started))
        }

        await check("Updates", "a built app, zipped and unpacked as an update is, passes the signature check the updater runs") { try await self.updateVerification() }

        // First, while the app is still as it was at launch: nothing is playing.
        // The window steps aside a while after the launch, so nothing that takes long may come before this.
        await check("Launch", "with nothing playing the window says what it waits for, then steps aside") { await self.launchWithNothingPlaying() }
        await check("Lyrics", "this copy of the app hears when words are said") { await self.hearsWords() }
        await check("Updates", "the large network for hearing words can be fetched, is the right one, and runs") { try await self.speechNetwork() }

        // Listening is on for a new install; the checks below have no audio to listen to, and with it on a song that has
        // just started waits for a first line that never comes.
        await check("Settings", "listening to the music is on in a fresh settings file, and off for the checks that follow") { self.listeningOnByDefault() }

        // The built-in demo song: lyrics, timing and every window.
        await check("Lyrics", "the demo song shows lyrics and lines advance on time") { await self.lineTiming(label: "demo song") }
        await check("Lyrics", "diagnostics report is complete") { await self.diagnostics() }
        await check("Windows", "top bar shows with its switch") { await self.topBarWindow() }
        await check("Windows", "the island shows around the camera") { await self.islandWindow() }
        await check("Windows", "top bar word-by-word modes (off, light up, reveal) all draw") { await self.wordModes() }
        await check("Work", "how much of a processor LyricBar needs") { await self.work(seconds: 6) }
        await check("Windows", "a closed group in Settings opens by clicking anywhere on its row, and closes again") { await self.groupClick() }
        await check("Windows", "full-screen lyrics open and close") { await self.fullScreen() }
        await check("Windows", "every full-screen look, effect, line count and font draws, with and without a break") { await self.fullScreenOptions() }
        await check("Windows", "Settings opens on every page") { await self.settingsPages() }
        await check("Windows", "The search finds every setting") { await self.settingsSearch() }
        await check("Settings", "The old gold default gives way to black and white, a picked color stays") {
            func accent(from saved: RGBAColor) -> RGBAColor? {
                guard let color = try? JSONEncoder().encode(saved), let text = String(data: color, encoding: .utf8) else { return nil }
                return try? JSONDecoder().decode(Preferences.self, from: Data("{\"uiAccent\":\(text)}".utf8)).accent
            }
            let blue = RGBAColor(hex: 0x6FA8FF)
            guard let fromGold = accent(from: AccentPalette.gold), let fromBlue = accent(from: blue) else { return .fail("an old settings file could not be read") }
            guard AccentPalette.matches(fromGold, AccentPalette.mono) else { return .fail("gold stayed") }
            guard AccentPalette.matches(fromBlue, blue) else { return .fail("a picked color was lost") }
            var picked = Preferences()
            picked.accent = AccentPalette.gold
            guard let data = try? JSONEncoder().encode(picked), let back = try? JSONDecoder().decode(Preferences.self, from: data),
                  AccentPalette.matches(back.accent, AccentPalette.gold) else { return .fail("gold picked now was not kept") }
            return .pass("as expected")
        }
        await check("Windows", "Welcome and Find-lyrics windows open") { await self.otherWindows() }
        await check("Links", "lyricbar:// links do what they say") { await self.urlLinks() }
        await check("Settings", "every on/off switch can be flipped without breaking anything") { await self.flipEverySwitch() }
        await check("Settings", "export and import give back the same settings") { await self.backupRoundTrip() }
        await check("Settings", "every language has the new texts") { await self.languages() }

        // A real song, handed to the app as if a music app were playing it (lyrics found online).
        await check("Real song", "lyrics are found for the song and its lines follow the clock") { await self.realSongTiming() }
        await check("Real song", "floating window follows its switch") { await self.floatingWindowReal() }
        await check("Real song", "menu: every item has an action that exists") { await self.menuItems() }
        await check("Real song", "a lyric line can be copied as a picture") { await self.lyricCard() }
        await check("Real song", "the menu bar panel: its buttons act on the song at once, it draws, and the icon opens the panel or the menu as set") { await self.menuBarPanel() }
        await check("Real song", "every song is moved to the key picked, and its own key is remembered") { await self.songKeys() }
        await check("Real song", "one switch turns every sound effect off and back on as it was") { await self.soundSwitch() }
        await check("Real song", "a saved sound comes back with one tap, from the menu too") { await self.soundProfiles() }
        await check("Real song", "a song's timing, found by listening, is there from the first second the next time, and can be forgotten") { await self.rememberedTiming() }
        await check("Real song", "a time set by hand gives way to what is sung when it is far off, and stays when it was set after listening") { await self.ownTimeAgainstHearing() }
        await check("Real song", "hide when paused hides the window and the menu says why") { await self.pausedHides() }
        await check("Real song", "a top bar that waits for the menu bar to hide says so, and one click shows it") { await self.waitingTopBar() }
        await check("Real song", "Time-the-lyrics window opens") { await self.syncEditorReal() }
        await check("Real song", "per-song timing nudges, resets and follows lyricbar://offset") { await self.offsets() }
        await check("Real song", "a song with no lyrics: notice, then hidden, and the menu says why") { await self.noLyricsSong() }
        await check("Real song", "the master switch stops showing and reading, and turns back on") { await self.masterSwitch() }
        await check("Real song", "lyrics in the middle of the lock screen show when locked, sit where asked, and go on unlock") { await self.lockLyricsInTheMiddle() }
        await check("Real song", "with lyrics in the middle, a quiet lock screen never switches to the full-screen view") { await self.lockScreenNeverSwitches() }
        await check("Real song", "the lock-screen lyrics can be placed by dragging a preview, and the place is kept") { await self.lockLyricsPlaced() }

        // The lookup itself, for a spread of songs.
        await check("Lookup", "live lookup finds timed lyrics for English and Chinese songs") { await self.lookups() }
        await check("Lookup", "Kugou gives word-by-word lyrics for real songs, and they replace LRCLIB's line-timed ones only when they agree") { await self.kugouWords() }
        await check("Lookup", "AMLL TTML DB gives hand-timed word-by-word lyrics, by Spotify's number or by name") { await self.amllWords() }
        await check("Lookup", "music videos (longer than the song) get lyrics, a studio guess and word timing") { await self.videoLookups() }

        // The YouTube option has no browser to read here, so its page script runs against a mock
        // page, its AppleScript is compiled, and a video is handed to the app as a browser would.
        await check("YouTube", "the option is off until it is switched on") { self.youTubeOffByDefault() }
        await check("YouTube", "the page script reads a mock YouTube page: video, position, caption tracks, caption download, ads, YouTube Music") { await self.youTubeReader() }
        await check("YouTube", "a video that lists no music is not looked up for lyrics, a song is, and the setting turns it off") { await self.youTubeSongCheck() }
        await check("YouTube", "the same event again and again is one line in the recent events, so the others are not pushed out") { self.eventLogRepeats() }
        await check("YouTube", "a description that arrives in pieces: the page's short text first, the whole description a moment later") { await self.youTubeDescriptionLater() }
        await check("YouTube", "the browser scripts compile for every supported browser installed here") { self.browserScriptsCompile() }
        await check("YouTube", "a video's own captions become the lyrics and the lines follow the clock") { await self.youTubeCaptionsAsLyrics() }
        await check("YouTube", "lyrics are lined up with the video's captions when it starts with an intro") { await self.youTubeAlignment() }
        await check("YouTube", "a video without usable captions is looked up by name, and the report says why") { await self.youTubeLookup() }
        await check("YouTube", "real YouTube Music pages: the song is read right and its lyrics are timed") { await self.youTubeMusicPages() }
        await check("YouTube", "a video without lyrics anywhere shows its automatic captions, and gives them up for lyrics that say the same") { await self.automaticCaptions() }
        await check("YouTube", "a song found by listening in a long video without a list gets its own place and lyrics, and can be taken back") { await self.heardInLongVideo() }
        await check("YouTube", "a video's own captions get the studio recording's word timing moved onto them") { await self.youTubeVideoWordTiming() }
        await check("YouTube", "a Mandarin song whose only captions are an English translation does not show the translation") { await self.youTubeTranslationIsNotLyrics() }
        await check("YouTube", "a music video longer than the studio recording gets its lyrics, moved by the extra length, with a note that it is a guess") { await self.youTubeVideoLongerThanRecording() }
        await check("Music sites", "a song from another music site is looked up by name") { await self.webPlayerLookup() }

        finish(took: Date().timeIntervalSince(started))
    }

    /// Lines read out by the Mac's own voice at times that are known, and heard the way a song is.
    private func hearsWords() async -> Outcome {
        guard WordModel.shared() != nil else { return .fail("the networks for hearing words are missing from the app") }
        guard WordModel.lexicon != nil else { return .fail("the pronunciations are missing from the app") }
        guard let strings = Embedded.strings, strings.contains("\t繁體中文\t日本語\t한국어\n"), strings.contains("\nSettings…\t設定…\t") else { return .fail("the interface's text in other languages is missing from the app") }
        guard Embedded.inFile("__words") == Embedded.words else { return .fail("the half of the program for Intel does not find the networks") }
        let texts = ["the paper boats are leaving", "silver birds above the harbour", "nobody remembers winter", "seven lanterns on the table",
                     "carry me across the river", "all the windows look like water", "morning trains are never early", "someone left the garden open",
                     "yellow leaves along the highway", "tell the captain we are ready"]
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hearing-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let result = await Task.detached { () -> (heard: Int, off: [Double], problem: String?) in
            let rate = 48_000.0
            var sound = [Float](repeating: 0, count: Int(rate * 3)), times: [Double] = []
            for (i, text) in texts.enumerated() {
                let file = folder.appendingPathComponent("\(i).wav"), say = Process()
                say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                say.arguments = ["-r", "150", "-o", file.path, "--data-format=LEF32@48000", text]
                do { try say.run() } catch { return (0, [], "the Mac's voice did not start: \(error)") }
                say.waitUntilExit()
                guard let audio = try? AVAudioFile(forReading: file), audio.length > 0,
                      let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)),
                      (try? audio.read(into: buffer)) != nil, let samples = buffer.floatChannelData?[0], audio.processingFormat.sampleRate == rate else { return (0, [], "the Mac's voice gave no sound") }
                let voice = Array(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
                let loud = voice.firstIndex { abs($0) > 0.02 } ?? 0
                times.append(Double(sound.count + loud) / rate)
                sound += voice + [Float](repeating: 0, count: Int(rate * 1.5))
            }
            guard let net = WordModel.shared() else { return (0, [], "the networks went missing") }
            let ear = WordEar(net: net, sampleRate: rate)
            ear.begin(at: 0)
            for from in Swift.stride(from: 0, to: sound.count, by: 24_000) { _ = ear.add(Array(sound[from..<min(from + 24_000, sound.count)])) }
            ear.finish()
            // Half a second early, as lyrics often are.
            let found = ear.believed(WordSounds.sounds(of: texts, lexicon: WordModel.lexicon), times: times.map { $0 - 0.5 })
            return (found.count, found.compactMap { i, line in line.starts.first.map { $0 - times[i] } }, nil)
        }.value
        if let problem = result.problem { return .fail(problem) }
        let near = result.off.filter { abs($0) < 0.35 }.count
        guard near >= 8 else { return .fail("heard \(result.heard) of \(texts.count) lines, \(near) of them where they were said") }
        return .pass("\(near) of \(texts.count) spoken lines were heard within 0.35 s of where they started")
    }

    private func speechNetwork() async throws -> Outcome {
        // It is large: nobody gets it without asking, whatever an older version had saved.
        let saved = try JSONDecoder().decode(Preferences.self, from: Data(#"{"useSpeechModel":true}"#.utf8))
        guard !Preferences().getSpeechModel, !saved.getSpeechModel else { return .fail("the large network would be fetched unasked") }
        guard SpeechModelStore.isForThisMac else { return .pass("this Mac has an Intel chip and does without") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("speech-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let began = Date()
        let file = try await SpeechModelStore.shared.fetch(into: folder)
        let fetched = Date().timeIntervalSince(began)
        let (steps, took) = await Task.detached { () -> (Int, Double) in
            guard let net = SpeechNet(file: file) else { return (0, 0) }
            let began = Date()
            let out = net.hear((0..<384_000).map { Float(sin(Double($0) * 0.08)) }, chosen: [SpeechNet.nothing])
            return (out.count, Date().timeIntervalSince(began))
        }.value
        guard steps == SpeechNet.steps(of: 384_000) else { return .fail("fetched, but it does not run (\(steps) steps)") }
        return .pass(String(format: "only when asked for; fetched in %.0f s; 24 s of sound took %.1f s", fetched, took))
    }

    private func listeningOnByDefault() -> Outcome {
        guard Preferences().listenToAlign else { return .fail("listening is off in a fresh settings file") }
        guard let old = try? JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)), old.listenToAlign else {
            return .fail("a settings file that says nothing about it loads with listening off")
        }
        store.prefs.listenToAlign = false
        return .pass("on in a fresh file; switched off here, where there is no sound to hear")
    }

    // MARK: YouTube

    private func youTubeOffByDefault() -> Outcome {
        guard !Preferences().youTubeEnabled else { return .fail("the option is on in a fresh settings file") }
        guard let old = try? JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)), !old.youTubeEnabled, old.youTubeCaptions else {
            return .fail("a settings file from an older version does not load with the option off")
        }
        guard controller.browser.status == .off, controller.browser.snapshot == nil else {
            return .fail("the browser reader is active while the option is off: \(controller.browser.status)")
        }
        return .pass("off in a fresh file and in a file from an older version")
    }

    /// The page's own text holds only the first lines of the description, and it is what arrives first. The songs are
    /// in the description that arrives next, and "no list" must not stick.
    private func youTubeDescriptionLater() async -> Outcome {
        let monitor = BrowserVideoMonitor()
        monitor.songEstimator = { names, _, duration in
            let step = duration / Double(max(names.count, 1))
            let entries = names.enumerated().map { TrackList.Entry(start: Double($0.offset) * step, end: Double($0.offset + 1) * step, text: $0.element, estimated: true) }
            return (entries, "stand-in estimate")
        }
        let page = "Welcome to Jukebox 🎧\nPress play, let the vinyl spin, and get lost in The Weeknd. …more\nPeople mentioned\nMusic\n7 songs\n" + String(repeating: "Blinding Lights The Weeknd After Hours ", count: 20)
        let whole = "Welcome to Jukebox 🎧\nPress play, let the vinyl spin, and get lost in The Weeknd.\n\n🎵 Tracklist\nBlinding Lights\nStarboy\nDie For You\nThe Hills\nSave Your Tears\nCall Out My Name\nI Feel It Coming\nCan't Feel My Face\n\nSubscribe to Jukebox for more Rewind playlists 🤍"
        guard let first = monitor.songListForTesting(id: "mix", description: page, title: "[Rewind] the weeknd songs", duration: 2086), first.isEmpty else {
            return .fail("the page's own text was taken for a list of songs")
        }
        guard monitor.songListForTesting(id: "mix", description: whole, title: "[Rewind] the weeknd songs", duration: 2086) == nil else {
            return .fail("the whole description that came after the page's text was not looked at (\"no list\" stuck)")
        }
        var list: [TrackList.Entry]?
        for _ in 0..<40 where list == nil {
            try? await Task.sleep(nanoseconds: 50_000_000)
            list = monitor.songListForTesting(id: "mix", description: whole, title: "[Rewind] the weeknd songs", duration: 2086)
        }
        guard let list, list.count == 8 else { return .fail("the songs were not split once the whole description arrived (\(list?.count ?? 0) songs)") }
        // The page's text coming back does not undo it.
        if monitor.songListForTesting(id: "mix", description: page, title: "[Rewind] the weeknd songs", duration: 2086)?.count != 8 {
            return .fail("the list was lost when the page's own text came again")
        }
        return .pass("8 songs found in the whole description after the page's short text had said \"no list\"")
    }

    private func youTubeSongCheck() async -> Outcome {
        func video(id: String, title: String, channel: String, extra: String) -> String {
            #"{"ok":true,"id":"\#(id)","title":"\#(title)","author":"\#(channel)","t":10,"dur":300,"n":1,"paused":false,"ad":false,"api":true,"tr":[]\#(extra)}"#
        }
        let monitor = BrowserVideoMonitor()
        // A lecture: the page's data was read, no music is listed, the category is not Music.
        monitor.readForTesting(json: video(id: "talk1", title: "How to learn Python in a weekend", channel: "Code School", extra: ##","cat":"Education","shk":true,"ht":["#python"]"##))
        guard monitor.snapshot == nil else { return .fail("a lecture was looked up for lyrics") }
        guard case .notASong = monitor.status else { return .fail("the status did not say it was not a song (\(monitor.status))") }
        // A song YouTube lists music for.
        monitor.readForTesting(json: video(id: "song1", title: "Blinding Lights", channel: "The Weeknd", extra: #","shk":true,"sh":[{"t":"Blinding Lights","a":"The Weeknd"}]"#))
        guard monitor.snapshot?.title == "Blinding Lights" else { return .fail("a video with music listed under it was not followed (\(monitor.snapshot?.title ?? "nothing"))") }
        // The page's data not read yet: nothing is decided, the video is followed as before.
        monitor.readForTesting(json: video(id: "unknown1", title: "Some Title Without Cues", channel: "Someone", extra: ""))
        guard monitor.snapshot?.title == "Some Title Without Cues" else { return .fail("a video the page said nothing about was skipped") }
        // With the setting off, the lecture is looked up too.
        monitor.configure(enabled: false, captions: true, songsOnly: false)
        monitor.readForTesting(json: video(id: "talk2", title: "How to learn Rust in a weekend", channel: "Code School", extra: #","cat":"Education","shk":true"#))
        guard monitor.snapshot?.title == "How to learn Rust in a weekend" else { return .fail("the setting did not turn the check off") }
        return .pass("a lecture is skipped, a video with music listed is followed, an unknown one is followed, and the setting turns the check off")
    }

    private func eventLogRepeats() -> Outcome {
        let log = EventLog.shared
        log.note("self-test: first")
        for _ in 0..<40 { log.note("self-test: same again") }
        log.note("self-test: last")
        let mine = log.lines.filter { $0.contains("self-test:") }
        guard mine.count == 3 else { return .fail("40 repeats of one event came out as \(mine.count - 2) lines: \(mine)") }
        guard mine[1].contains("40 times") else { return .fail("the repeated event does not say how often it came: \(mine[1])") }
        return .pass("40 repeats are one line that says how often")
    }

    private func youTubeReader() async -> Outcome {
        guard let context = JSContext() else { return .fail("JavaScriptCore is not available") }
        var thrown: [String] = []
        context.exceptionHandler = { _, exception in thrown.append(exception?.toString() ?? "unknown error") }
        var problems: [String] = []
        func expect(_ ok: Bool, _ what: String) { if !ok { problems.append(what) } }
        func js(_ code: String) -> String { context.evaluateScript(code)?.toString() ?? "" }

        let plain = BrowserVideoScript.readerJS(fetch: nil)
        expect(!plain.contains("\"") && !plain.contains("\\") && !plain.contains("\n"), "the script has a double quote, a backslash or a line break, so it cannot sit in an AppleScript string")

        context.evaluateScript("""
        var window = this;
        var location = { hostname: 'www.youtube.com', search: '' };
        var captionText = '{"events":[{"tStartMs":1000,"dDurationMs":1000,"segs":[{"utf8":"Hi"}]}]}';
        var isAd = false;
        var responseID = 'abc123';
        var videoLength = 200, description = '', pageDescription = '';
        function makeStore(start) {
          var data = start;
          return {
            get length() { return Object.keys(data).length; },
            key: function(i) { return Object.keys(data)[i]; },
            getItem: function(k) { return Object.prototype.hasOwnProperty.call(data, k) ? data[k] : null; },
            setItem: function(k, v) { data[k] = String(v); },
            removeItem: function(k) { delete data[k]; },
            dump: function() { return JSON.stringify(data); }
          };
        }
        var localStorage = makeStore({ 'yt-player-caption-sticky-language': 'fr', 'unrelated': '1' });
        var sessionStorage = makeStore({});
        var captionsOn = false, selected = {}, entries = [], loadCount = 0, styles = [];
        var offered = [{ languageCode: 'en', kind: '', vss_id: '.en.x' }, { languageCode: 'en', kind: 'asr', vss_id: 'a.en' }];
        var player = {
          classList: { contains: function(c) { return isAd && c === 'ad-showing'; } },
          getVideoData: function() { return { video_id: 'abc123', title: 'Artist - Song (Official Video)', author: 'Artist' }; },
          getPlayerResponse: function() { return { videoDetails: { videoId: responseID, shortDescription: description }, microformat: { playerMicroformatRenderer: { category: 'Music' } }, captions: { playerCaptionsTracklistRenderer: { captionTracks: [
            { languageCode: 'en', kind: '', baseUrl: 'https://www.youtube.com/api/timedtext?v=abc123&lang=en&fmt=srv3' },
            { languageCode: 'en', kind: 'asr', baseUrl: 'https://www.youtube.com/api/timedtext?v=abc123&lang=en&kind=asr' } ] } } }; },
          loadModule: function(m) { if (m === 'captions') { captionsOn = true; loadCount++; } },
          unloadModule: function(m) { if (m === 'captions') { captionsOn = false; selected = {}; } },
          getOption: function(m, o) { if (o === 'tracklist') return captionsOn ? offered : []; if (o === 'track') return selected; return null; },
          setOption: function(m, o, t) {
            if (o !== 'track') return;
            selected = t;
            localStorage.setItem('yt-player-caption-persistence', 'true');
            sessionStorage.setItem('yt-player-caption-language-preferences', 'en');
            var entry = { name: 'https://www.youtube.com/api/timedtext?v=abc123&caps=asr&lang=' + t.languageCode + (t.kind === 'asr' ? '&kind=asr' : '') + '&potc=1&pot=PLAYERTOKEN&fmt=json3&c=WEB' };
            if (!bufferFull) entries.push(entry);
            observers.slice().forEach(function(o) { o.callback({ getEntries: function() { return [entry]; } }); });
          }
        };
        var bufferFull = false, observers = [];
        var PerformanceObserver = function(callback) { this.callback = callback; };
        PerformanceObserver.prototype.observe = function() { observers.push(this); };
        PerformanceObserver.prototype.disconnect = function() { observers = observers.filter(function(o) { return o !== this; }, this); };
        var performance = { getEntriesByType: function() { return entries; }, setResourceTimingBufferSize: function() {} };
        var setTimeout = function(f) { f(); };
        var fakeNow = 1700000000000;
        Date.now = function() { fakeNow += 250; return fakeNow; };
        var bar = {};
        function makeVideo() { return { get duration() { return videoLength; }, currentTime: 12.5, paused: false, ended: false, playbackRate: 1, preservesPitch: true, ls: {}, addEventListener: function(n, f) { (this.ls[n] = this.ls[n] || []).push(f); }, fire: function(n) { (this.ls[n] || []).forEach(function(f) { f(); }); } }; }
        var theVideo = makeVideo();
        var flexyData = null, watchPage = '', commentTexts = [];
        var document = {
          title: 'tab title',
          querySelector: function(q) {
            if (q === 'video') return theVideo;
            if (q === 'ytd-watch-flexy') return flexyData ? { getAttribute: function(a) { return a === 'video-id' ? 'abc123' : null; }, data: flexyData } : null;
            if (q === '#description-inline-expander') return pageDescription ? { innerText: pageDescription.slice(0, 20), textContent: pageDescription } : null;
            if (q === 'ytmusic-player-bar .title') return { textContent: '  Blinding Lights ' };
            if (q === 'ytmusic-player-bar .byline') return { textContent: 'The Weeknd • After Hours • 2020' };
            return null;
          },
          getElementById: function(i) { return i === 'movie_player' ? player : null; },
          querySelectorAll: function(q) { return String(q).indexOf('comment') >= 0 ? commentTexts.map(function(t) { return { textContent: t }; }) : []; },
          createElement: function(tag) { var el = { tag: tag, textContent: '', remove: function() { var i = styles.indexOf(el); if (i >= 0) styles.splice(i, 1); } }; return el; },
          head: { appendChild: function(el) { styles.push(el); } }
        };
        var fetched = [];
        function fetch(url) { fetched.push(url); var body = String(url).indexOf('/watch?v=') === 0 ? watchPage : captionText; return Promise.resolve({ status: 200, text: function() { return Promise.resolve(body); } }); }
        """)

        func read(_ request: CaptionFetchRequest?) -> BrowserVideoState? {
            guard let text = context.evaluateScript(BrowserVideoScript.readerJS(fetch: request))?.toString(),
                  let data = text.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(BrowserVideoState.self, from: data)
        }

        if let first = read(nil) {
            expect(first.ok && first.id == "abc123" && first.music == false, "the video was not recognised")
            expect(first.t == 12.5 && first.dur == 200 && first.paused == false && first.ad == false, "position, length or play state is wrong")
            expect(first.tr?.count == 2 && first.tr?.map { $0.k ?? "" } == ["", "asr"], "the caption tracks were not listed")
            expect(first.cat == "Music", "the video's category was not read")
            expect(first.cs == nil, "a caption download started without being asked")
            expect(first.n != nil, "no page clock")
        } else { problems.append("the first read gave nothing usable") }

        // The speed the person chose goes onto the video, and comes off again when they switch it off,
        // even for a video element made since (YouTube carries the speed over) and without touching a
        // speed the person set in YouTube themselves.
        func rate() -> Double { context.evaluateScript("theVideo.playbackRate")?.toDouble() ?? -1 }
        func keepsPitch() -> Bool { context.evaluateScript("theVideo.preservesPitch")?.toBool() ?? false }
        let savedSpeed = (BrowserVideoScript.speed, BrowserVideoScript.speedFollowsPitch)
        BrowserVideoScript.speedFollowsPitch = true
        BrowserVideoScript.speed = 0.85
        _ = read(nil)
        expect(abs(rate() - 0.85) < 0.001 && !keepsPitch(), "the chosen speed was not put on the video (rate \(rate()), keeps pitch \(keepsPitch()))")
        // YouTube sets its own speed when the next video loads: the chosen one goes back on at once, not at the next look.
        context.evaluateScript("theVideo.playbackRate = 1; theVideo.preservesPitch = true; theVideo.fire('loadedmetadata');")
        expect(abs(rate() - 0.85) < 0.001 && !keepsPitch(), "the next video was not put at the chosen speed as it loaded (rate \(rate()), keeps pitch \(keepsPitch()))")
        BrowserVideoScript.speed = 1
        _ = read(nil)
        expect(rate() == 1 && keepsPitch(), "switching the speed off did not put the video back to normal (rate \(rate()), keeps pitch \(keepsPitch()))")
        context.evaluateScript("theVideo.playbackRate = 1.3; theVideo.fire('ratechange');")
        expect(rate() == 1.3, "with the speed off, a speed change in the page was undone (\(rate()))")
        context.evaluateScript("theVideo.playbackRate = 1;")
        BrowserVideoScript.speed = 1.4
        BrowserVideoScript.speedFollowsPitch = false
        _ = read(nil)
        expect(abs(rate() - 1.4) < 0.001 && keepsPitch(), "a speed with the pitch kept was not put on the video (rate \(rate()), keeps pitch \(keepsPitch()))")
        context.evaluateScript("var carried = theVideo.playbackRate; theVideo = makeVideo(); theVideo.playbackRate = carried;")
        BrowserVideoScript.speed = 1
        _ = read(nil)
        expect(rate() == 1, "a video element made after the speed was set stayed at the chosen speed (\(rate()))")
        context.evaluateScript("theVideo.playbackRate = 1.5;")
        _ = read(nil)
        expect(rate() == 1.5, "a speed the person set in YouTube themselves was changed (\(rate()))")
        expect(js("sessionStorage.dump()") == "{}", "the speed left a note behind in the tab after it was put back: \(js("sessionStorage.dump()"))")
        // A speed the person picks in the player itself while LyricBar's is on is theirs: it stays, and the page says so,
        // so LyricBar's setting can follow it. A reset by the page just after a video loads is still put back.
        BrowserVideoScript.speed = 0.85
        BrowserVideoScript.speedFollowsPitch = true
        context.evaluateScript("theVideo = makeVideo();")
        _ = read(nil)
        context.evaluateScript("theVideo.__lbm = Date.now() - 5000; theVideo.playbackRate = 1.25; theVideo.fire('ratechange');")
        expect(abs(rate() - 1.25) < 0.001, "a speed picked in the player was put back at once (\(rate()))")
        let picked = read(nil)
        expect(picked?.u == 1.25 && abs(rate() - 1.25) < 0.001, "the page did not report the speed picked in the player, or put the old one back (rate \(rate()), reported \(String(describing: picked?.u)))")
        BrowserVideoScript.speed = 1.25
        let followed = read(nil)
        expect((followed?.u ?? 0) == 0 && abs(rate() - 1.25) < 0.001, "after LyricBar followed the player's speed the page kept reporting it (\(String(describing: followed?.u)))")
        context.evaluateScript("theVideo.fire('loadstart'); theVideo.playbackRate = 1; theVideo.fire('ratechange');")
        expect(abs(rate() - 1.25) < 0.001, "a reset by the page just after a load was not put back (\(rate()))")
        BrowserVideoScript.speed = 1
        _ = read(nil)
        expect(rate() == 1, "switching the speed off after the person's own speed did not put the video back (\(rate()))")
        // Putting the pages back when the reading stops uses its own small script.
        BrowserVideoScript.speed = 0.85
        BrowserVideoScript.speedFollowsPitch = true
        context.evaluateScript("theVideo = makeVideo();")
        _ = read(nil)
        expect(abs(rate() - 0.85) < 0.001, "the speed was not put on the video again (\(rate()))")
        expect(!BrowserVideoScript.restoreJS.contains("\"") && !BrowserVideoScript.restoreJS.contains("\\") && !BrowserVideoScript.restoreJS.contains("\n"), "the restore script has a double quote, a backslash or a line break")
        context.evaluateScript("theVideo = (function() { var v = makeVideo(); v.playbackRate = 0.85; v.preservesPitch = false; return v; })();")
        expect(js(BrowserVideoScript.restoreJS) == "reset" && rate() == 1 && keepsPitch(), "the restore script did not put a slowed page back (rate \(rate()))")
        expect(js(BrowserVideoScript.restoreJS) == "ok", "the restore script changed a page that was already normal")
        (BrowserVideoScript.speed, BrowserVideoScript.speedFollowsPitch) = savedSpeed
        context.evaluateScript("sessionStorage.removeItem('lbRate'); theVideo = makeVideo();")

        // Chrome may run the script where the page's own objects can't be seen: the page's address
        // and text still say which video it is.
        context.evaluateScript("""
        var savedVideoData = player.getVideoData, savedResponse = player.getPlayerResponse;
        player.getVideoData = undefined; player.getPlayerResponse = undefined;
        location.search = '?v=abc123&list=RDabc123&start_radio=1';
        document.title = '(2) Artist - Song (Official Video) - YouTube';
        """)
        if let bare = read(nil) {
            expect(bare.ok && bare.id == "abc123" && bare.api == false, "without the player's objects the video was not recognised from the page address")
            expect(bare.title == "Artist - Song (Official Video)", "the title was not taken from the page's own title: \(bare.title ?? "none")")
            expect(bare.tr?.isEmpty == true && bare.t == 12.5, "the bare read should list no caption tracks but still give the position")
        } else { problems.append("the read without the player's objects gave nothing") }
        context.evaluateScript("player.getVideoData = savedVideoData; player.getPlayerResponse = savedResponse; location.search = ''; document.title = 'tab title';")

        // A playlist or a Mix moves on to the next video in the same tab: the next read must be that
        // song, never the one before, and the first video's caption tracks must not follow it.
        context.evaluateScript("""
        var firstVideoData = player.getVideoData;
        player.getVideoData = function() { return { video_id: 'def456', title: 'Other Singer - Other Song [Lyrics]', author: 'Other Singer - Topic' }; };
        location.search = '?v=def456&list=RDabc123&start_radio=1&index=2';
        """)
        if let next = read(nil) {
            expect(next.ok && next.id == "def456", "the next video in a playlist was not read as a new video (id \(next.id ?? "none"))")
            expect(next.title == "Other Singer - Other Song [Lyrics]" && next.author == "Other Singer - Topic", "the next video's title and channel were not read: \(next.title ?? "none") / \(next.author ?? "none")")
            expect(next.tr?.isEmpty == true, "the caption tracks of the video before were given for the next video")
        } else { problems.append("the read after the playlist moved on gave nothing") }
        context.evaluateScript("player.getVideoData = firstVideoData; location.search = '';")

        // A long video that lists its songs with times sends its description, so the app can split it into songs.
        // A short one never does, even with times in it.
        context.evaluateScript("""
        var nl = String.fromCharCode(10);
        description = ['Tracklist', '0:00 Eve - Kaikai Kitan', '3:40 Ado - Usseewa', '7:22 LiSA - Gurenge'].join(nl);
        """)
        if let short = read(nil) {
            expect(short.desc == nil && short.dd == nil, "a 200 s video sent its description")
        } else { problems.append("the read of a short video with times in its description gave nothing") }
        context.evaluateScript("videoLength = 1500;")
        if let long = read(nil) {
            expect(long.desc?.contains("3:40 Ado - Usseewa") == true, "a long video that lists songs did not send its description (\(long.desc ?? "none"))")
            expect(long.dd?.contains("player:") == true && long.dd?.contains("times:3") == true, "the note on where the description came from is wrong (\(long.dd ?? "none"))")
            let entries = TrackList.parse(description: long.desc ?? "", duration: 1500) ?? []
            expect(entries.count == 3 && entries[1].start == 220, "the description read from the page did not split into three songs (\(entries.count))")
        } else { problems.append("the read of a long video with a list of songs gave nothing") }
        // When the player's own answer has no description, the one written on the page is used.
        context.evaluateScript("""
        pageDescription = description; description = '';
        """)
        if let page = read(nil) {
            expect(page.desc?.contains("7:22 LiSA - Gurenge") == true, "the description on the page was not used when the player gave none (\(page.dd ?? "no note"))")
            expect(page.dd?.contains("text:") == true, "the note did not say the page's text was used (\(page.dd ?? "none"))")
        } else { problems.append("the read with only the page's description gave nothing") }
        // A list of songs with no times is sent too, so the app can work out where each starts.
        context.evaluateScript("""
        pageDescription = '';
        description = ['Welcome', '', 'Tracklist', 'Blinding Lights', 'Starboy', 'Die For You', '', 'Subscribe'].join(nl);
        """)
        if let names = read(nil) {
            expect(names.desc?.contains("Starboy") == true, "a long video that names songs without times did not send its description (\(names.dd ?? "none"))")
            expect((UntimedSongList.names(in: names.desc ?? "")?.count ?? 0) == 3, "the names were not read from the description the page sent")
        } else { problems.append("the read of a long video with a list of names gave nothing") }
        // A video reached by clicking from another one: the player gives no description and the text on the page
        // holds only its first lines (and a lot else). The whole description is in the page's own data.
        context.evaluateScript(#"""
        videoLength = 2086; description = '';
        pageDescription = 'Welcome to Jukebox' + nl + 'Press play ... more' + nl + 'People mentioned ' + new Array(60).join('padding ');
        flexyData = { currentVideoEndpoint: { watchEndpoint: { videoId: 'abc123' } }, contents: { twoColumnWatchNextResults: { results: { results: { contents: [
          { videoPrimaryInfoRenderer: {} },
          { videoSecondaryInfoRenderer: { attributedDescription: { content: ['Welcome to Jukebox', '', '🎵 Tracklist', 'Blinding Lights', 'Starboy', 'Die For You', 'The Hills', '', 'Subscribe'].join(nl) } } } ] } } } } };
        """#)
        if let data = read(nil) {
            expect(data.desc?.contains("Starboy") == true, "the description in the page's data was not used (\(data.dd ?? "none"))")
            expect(data.dd?.contains("used:next") == true, "the note did not say the page's data was used (\(data.dd ?? "none"))")
            expect((UntimedSongList.names(in: data.desc ?? "")?.count ?? 0) == 4, "the songs were not read from the description in the page's data")
        } else { problems.append("the read with the description only in the page's data gave nothing") }
        // The same, with the data of another video still on the page: it is not used.
        context.evaluateScript("flexyData.currentVideoEndpoint.watchEndpoint.videoId = 'other999';")
        if let other = read(nil) {
            expect(other.desc?.contains("Starboy") != true, "the description of another video was used (\(other.dd ?? "none"))")
        } else { problems.append("the read with another video's data gave nothing") }
        // With neither, the page is asked for once, and its own description is used on the next read.
        context.evaluateScript(#"""
        flexyData = null; delete window.__lbDescFetch;
        watchPage = '<html>{"videoDetails":{"videoId":"abc123","title":"Mix","shortDescription":"Welcome\\n\\n\\ud83c\\udfb5 Tracklist\\nBlinding Lights\\nStarboy\\nDie For You\\n\\nSubscribe \\u0026 more \\"quoted\\"","isCrawlable":true}}</html>';
        """#)
        _ = read(nil)
        if let asked = read(nil) {
            expect(js("fetched.join(' ')").contains("/watch?v=abc123"), "the page was not asked for its own description")
            expect(asked.dd?.contains("used:fetched") == true && asked.desc?.contains("Die For You") == true, "the description the page sent was not used (\(asked.dd ?? "none"))")
            expect((UntimedSongList.names(in: asked.desc ?? "")?.count ?? 0) == 3, "the songs were not read from the page's own description")
        } else { problems.append("the read after asking the page for its description gave nothing") }
        // A video whose songs are in the pinned comment, with the music YouTube lists and the hashtags: all three are read.
        context.evaluateScript(#"""
        videoLength = 3600; description = ''; pageDescription = 'Playlist ... more';
        flexyData = { currentVideoEndpoint: { watchEndpoint: { videoId: 'abc123' } }, contents: { twoColumnWatchNextResults: { results: { results: { contents: [
          { videoPrimaryInfoRenderer: { superTitleLink: { runs: [{ text: '#sza' }, { text: ' ' }, { text: '#Playlist' }] } } },
          { videoSecondaryInfoRenderer: { attributedDescription: { content: 'No list here' } } } ] } } } },
          engagementPanels: [{ engagementPanelSectionListRenderer: { content: { structuredDescriptionContentRenderer: { items: [{ horizontalCardListRenderer: { cards: [
            { videoAttributeViewModel: { title: 'Kill Bill', subtitle: 'SZA', onTap: { innertubeCommand: { watchEndpoint: { videoId: 'k1' } } } } },
            { videoAttributeViewModel: { title: 'BMF', subtitle: 'SZA', onTap: { innertubeCommand: { watchEndpoint: { videoId: 'k2' } } } } },
            { videoAttributeViewModel: { title: 'Not a song', subtitle: 'x', onTap: { innertubeCommand: { browseEndpoint: {} } } } } ] } }] } } } }] };
        commentTexts = ['nice playlist', ['[ 00:00:00 ] : Kill Bill', '[ 00:02:33 ] : BMF', '[ 00:05:28 ] : Luther'].join(nl)];
        window.__lbSeen = { abc123: 1 };
        """#)
        if let rich = read(nil) {
            expect(rich.sh?.count == 2 && rich.sh?.first?.t == "Kill Bill" && rich.sh?.first?.a == "SZA", "the music YouTube lists under the description was not read (\(rich.sh?.count ?? 0) songs)")
            expect(rich.shk == true, "the page's description data was not noted as read")
            expect(rich.ht?.contains("#Playlist") == true, "the hashtags were not read (\(rich.ht ?? []))")
            expect(rich.dd?.contains("used:comment") == true && rich.desc?.contains("[ 00:02:33 ] : BMF") == true, "the pinned comment with the song times was not used (\(rich.dd ?? "none"))")
            expect((TrackList.parse(description: rich.desc ?? "", duration: 3600)?.count ?? 0) == 3, "the times in the comment did not split into three songs")
        } else { problems.append("the read of a video with a shelf, hashtags and a pinned comment gave nothing") }
        // Comments that have only just appeared are not trusted: they may still be the last video's.
        context.evaluateScript("window.__lbSeen = { abc123: fakeNow + 100000 };")
        if let fresh = read(nil) {
            expect(fresh.dd?.contains("used:comment") != true, "comments that had just appeared were used")
        } else { problems.append("the read with fresh comments gave nothing") }
        context.evaluateScript("videoLength = 200; description = ''; pageDescription = ''; flexyData = null; watchPage = ''; commentTexts = [];")
        if let plain = read(nil) { expect(plain.desc == nil, "a video with no list sent a description") }

        // The music section's credits (Song, Artist, Album, Licenses) are read from the page's data, and from the page itself when its data has none.
        func creditSongs(_ state: BrowserVideoState) -> [ShelfSong] {
            MusicCredits.songs(in: (state.mr ?? []).map { lockup in lockup.map { MusicCredits.Row(label: $0.l ?? "", value: $0.v ?? "") } })
        }
        context.evaluateScript(#"""
        videoLength = 200; description = ''; pageDescription = ''; commentTexts = [];
        var creditPanels = [{ engagementPanelSectionListRenderer: { content: { structuredDescriptionContentRenderer: { items: [
          { expandableVideoDescriptionBodyRenderer: { attributedDescriptionBodyText: { content: 'Some words about the video' } } },
          { videoDescriptionMusicSectionRenderer: { carouselLockups: [{ carouselLockupRenderer: { infoRows: [
            { infoRowRenderer: { title: { simpleText: 'SONG' }, defaultMetadata: { simpleText: 'Made Up Tune' } } },
            { infoRowRenderer: { title: { simpleText: 'ARTIST' }, defaultMetadata: { runs: [{ text: 'Made Up' }, { text: ' Singer' }] } } },
            { infoRowRenderer: { title: { simpleText: 'ALBUM' }, defaultMetadata: { simpleText: 'Made Up Album' } } },
            { infoRowRenderer: { title: { simpleText: 'LICENSES' }, expandedMetadata: { simpleText: 'A Label' } } }] } }] } }] } } } }];
        flexyData = { currentVideoEndpoint: { watchEndpoint: { videoId: 'abc123' } }, engagementPanels: creditPanels };
        """#)
        if let credited = read(nil) {
            expect(creditSongs(credited) == [ShelfSong(title: "Made Up Tune", artist: "Made Up Singer")], "the music section's credits were not read from the page's data (\(credited.mr?.count ?? 0) songs, \(credited.mu ?? "no note"))")
            expect(credited.mu?.contains("credits:1") == true, "the note on the music section is wrong: \(credited.mu ?? "none")")
        } else { problems.append("the read of a video with credits gave nothing") }
        context.evaluateScript(#"""
        flexyData = null; delete window.__lbMusicFetch; delete window.__lbMusicAt; fetched = [];
        watchPage = '<html><script>var ytInitialData = ' + JSON.stringify({ engagementPanels: creditPanels }) + ';</script></html>';
        """#)
        var fromThePage: BrowserVideoState?
        for _ in 0..<12 {
            if let again = read(nil), again.mr?.isEmpty == false { fromThePage = again; break }
        }
        if let fromThePage {
            expect(creditSongs(fromThePage) == [ShelfSong(title: "Made Up Tune", artist: "Made Up Singer")], "the credits the page's own data holds were not read")
            expect(js("fetched.join(' ')").contains("/watch?v=abc123"), "the page was not asked for its own data")
        } else { problems.append("the page was asked for its data, but no credits came of it (\(read(nil)?.mu ?? "no read"))") }
        context.evaluateScript("videoLength = 200; flexyData = null; watchPage = ''; delete window.__lbMusicFetch; delete window.__lbMusicAt;")
        if let nothing = read(nil) { expect(nothing.mr == nil && nothing.sh == nil, "a video with no music section was given songs") }

        let request = CaptionFetchRequest(id: "abc123", language: "en", kind: "")
        if let started = read(request) {
            expect(started.cs == "loading", "the caption download did not start (state \(started.cs ?? "none"))")
        } else { problems.append("the read that starts the caption download gave nothing") }
        let urls = context.evaluateScript("fetched.join(' ')")?.toString() ?? ""
        expect(urls.contains("fmt=json3") && !urls.contains("fmt=srv3") && urls.contains("lang=en"), "the caption address was wrong: \(urls)")
        expect(urls.contains("pot=PLAYERTOKEN"), "the address the player made for itself was not the one fetched: \(urls)")
        let storedBefore = #"{"yt-player-caption-sticky-language":"fr","unrelated":"1"}"#
        expect(js("String(captionsOn)") == "false" && js("String(selected.languageCode)") == "undefined", "the player was left showing captions")
        expect(js("String(styles.length)") == "0", "the style that hides the captions was left in the page")
        expect(js("localStorage.dump()") == storedBefore, "the page's stored caption settings were not put back: \(js("localStorage.dump()"))")
        expect(js("sessionStorage.dump()") == "{}", "the session's caption settings were not put back")
        if let done = read(request) {
            expect(done.cs == "done" && done.cb != nil && done.cb == context.evaluateScript("captionText")?.toString(), "the caption file did not come back (state \(done.cs ?? "none"))")
            expect(YouTubeCaptions.parse(json3: done.cb ?? "").count == 1, "the caption file could not be read")
        } else { problems.append("the read that collects the captions gave nothing") }
        if let after = read(nil) {
            expect(after.cs == "done" && after.cb == nil, "the caption file came back twice")
        }
        // Asked for again (a Reload) it is downloaded again.
        if let again = read(request) { expect(again.cs == "loading", "captions were not fetched a second time") }

        // The player does not list the track: the page says why and puts everything back.
        context.evaluateScript("delete window.__lbCap; offered = []; entries = []; fetched = [];")
        _ = read(request)
        if let missing = read(request) {
            expect(missing.cs == "fail" && missing.ce?.contains("no caption tracks") == true, "an empty track list was not reported (state \(missing.cs ?? "none"), \(missing.ce ?? ""))")
        } else { problems.append("the read after an empty track list gave nothing") }
        expect(js("String(captionsOn)") == "false" && js("String(styles.length)") == "0" && js("localStorage.dump()") == storedBefore, "a failed download left the page changed")

        // Captions the person already switched on come back as they were.
        context.evaluateScript("""
        delete window.__lbCap; fetched = []; entries = []; loadCount = 0;
        offered = [{ languageCode: 'en', kind: '', vss_id: '.en.x' }];
        captionsOn = true; selected = { languageCode: 'fr', kind: '', vss_id: '.fr.x' };
        """)
        _ = read(request)
        if let on = read(request) {
            expect(on.cs == "done", "captions the person had on stopped the download (state \(on.cs ?? "none"), \(on.ce ?? ""))")
        }
        expect(js("String(captionsOn)") == "true" && js("selected.languageCode") == "fr", "the person's own captions were not put back")
        expect(js("localStorage.dump()") == storedBefore && js("sessionStorage.dump()") == "{}", "the stored caption settings changed while the person's captions were on")
        expect(js("fetched.join(' ')").contains("pot=PLAYERTOKEN") && js("String(styles.length)") == "0", "the player's own request was not used with the person's captions on")

        // A page that has used up its list of requests is still watched for the new one.
        context.evaluateScript("""
        delete window.__lbCap; fetched = []; entries = []; loadCount = 0; bufferFull = true;
        captionsOn = false; selected = {};
        """)
        _ = read(request)
        if let full = read(request) { expect(full.cs == "done", "a full request list stopped the download (state \(full.cs ?? "none"), \(full.ce ?? ""))") }
        expect(js("fetched.join(' ')").contains("pot=PLAYERTOKEN") && js("String(captionsOn)") == "false", "the request was not seen when the page's list was full")
        context.evaluateScript("bufferFull = false;")

        // When the player has already asked for the captions its address is used as it is.
        context.evaluateScript("""
        delete window.__lbCap; fetched = []; loadCount = 0;
        entries = [{ name: 'https://www.youtube.com/api/timedtext?v=abc123&lang=en&pot=ALREADY&fmt=json3' }];
        """)
        _ = read(request)
        _ = read(request)
        expect(js("fetched.join(' ')").contains("pot=ALREADY") && js("String(loadCount)") == "0", "an address the player had already made was not used")
        context.evaluateScript("captionsOn = false; selected = {}; entries = []; offered = [{ languageCode: 'en', kind: '', vss_id: '.en.x' }];")

        // An advertisement is not the video: nothing is started while it plays.
        context.evaluateScript("delete window.__lbCap; fetched = []; isAd = true;")
        if let during = read(request) { expect(during.cs == nil, "captions were started during an advertisement") }
        context.evaluateScript("isAd = false;")

        context.evaluateScript("isAd = true;")
        if let ad = read(nil) { expect(ad.ad == true, "an advertisement was not noticed") }
        context.evaluateScript("isAd = false; responseID = 'other';")
        if let stale = read(nil) { expect(stale.tr?.isEmpty == true, "caption tracks of another video were offered") }
        context.evaluateScript("responseID = 'abc123'; location.hostname = 'music.youtube.com';")
        if let music = read(nil) {
            expect(music.music == true && music.mt == "Blinding Lights" && music.mb?.hasPrefix("The Weeknd") == true, "the YouTube Music player bar was not read")
        } else { problems.append("YouTube Music gave nothing") }
        context.evaluateScript("document.querySelector = function(q) { return null; };")
        if let none = read(nil) { expect(!none.ok, "a page with no video was taken for a video") }

        // Another music site: the page's media session names the song, its audio element gives the time.
        context.evaluateScript("""
        location.hostname = 'music.amazon.com';
        var navigator = { mediaSession: { metadata: { title: 'Blinding Lights', artist: 'The Weeknd', album: 'After Hours', artwork: [{ src: 'https://example.com/s.jpg' }, { src: 'https://example.com/l.jpg' }] } } };
        var mediaOnPage = [{ duration: 200, currentTime: 61.5, paused: false, ended: false }];
        document.querySelectorAll = function(q) { return mediaOnPage; };
        """)
        if let web = read(nil) {
            expect(web.ok && web.web == true && web.site == "music.amazon.com", "a music site's page was not recognised as one")
            expect(web.title == "Blinding Lights" && web.author == "The Weeknd" && web.album == "After Hours", "the song, artist and album were not read from the media session")
            expect(web.art == "https://example.com/l.jpg", "the cover was not read from the media session")
            expect(web.t == 61.5 && web.dur == 200 && web.paused == false, "the time or length was not read from the page's player")
        } else { problems.append("a music site gave nothing") }
        context.evaluateScript("mediaOnPage = [{ duration: 200, currentTime: 61.5, paused: true, ended: false }, { duration: 30, currentTime: 2, paused: false, ended: false }];")
        if let playing = read(nil) { expect(playing.dur == 30 && playing.paused == false, "the player that is playing was not preferred to a paused one") }
        context.evaluateScript("mediaOnPage = [{ duration: 200, currentTime: 61.5, paused: true, ended: false }];")
        if let paused = read(nil) { expect(paused.ok && paused.paused == true, "a paused song was not reported as paused") }
        context.evaluateScript("mediaOnPage = [];")
        if let empty = read(nil) { expect(!empty.ok, "a page with a media session but no player was taken for a song") }
        context.evaluateScript("mediaOnPage = [{ duration: 200, currentTime: 5, paused: false, ended: false }]; navigator = {};")
        if let silent = read(nil) { expect(!silent.ok, "a page that does not say what is playing was taken for a song") }
        context.evaluateScript("location.hostname = 'music.youtube.com';")

        if !thrown.isEmpty { problems.append("the page script threw: \(thrown.prefix(2).joined(separator: "; "))") }
        guard problems.isEmpty else { return .fail(problems.joined(separator: "; ")) }
        return .pass("\(plain.count) characters of script, run against a mock page")
    }

    private func browserScriptsCompile() -> Outcome {
        var compiled: [String] = []
        var problems: [String] = []
        for browser in VideoBrowser.allCases {
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) != nil else { continue }
            let sources = [
                BrowserVideoScript.scan(browser, js: BrowserVideoScript.readerJS(fetch: CaptionFetchRequest(id: "abc", language: "en", kind: ""))),
                BrowserVideoScript.tab(browser, window: 1, tab: 2, js: "1+1"),
            ]
            for source in sources {
                guard let script = NSAppleScript(source: source) else { problems.append("\(browser.displayName): no script"); continue }
                var error: NSDictionary?
                if !script.compileAndReturnError(&error) {
                    problems.append("\(browser.displayName): \((error?["NSAppleScriptErrorMessage"] as? String) ?? "unknown")")
                }
            }
            compiled.append(browser.displayName)
        }
        if compiled.isEmpty { return .skip("none of the supported browsers is installed on this Mac") }
        guard problems.isEmpty else { return .fail(problems.joined(separator: "; ")) }
        return .pass("compiled for \(compiled.joined(separator: ", "))")
    }

    /// Hands the app a video as the browser reader would.
    private func playYouTube(_ id: String, _ title: String, _ artist: String, seconds: Double, at position: Double, captions: CaptionOutcome) {
        controller.setDemo(false)
        app.monitor.pollingPausedForTesting = true
        app.monitor.setSnapshotForTesting(nil)
        controller.browser.setForTesting(
            snapshot: PlaybackSnapshot(
                trackID: "youtube:\(id)", title: title, artist: artist, album: "", duration: seconds,
                artworkURL: nil, isPlaying: true, position: position, sampledAt: ProcessInfo.processInfo.systemUptime
            ),
            outcome: captions
        )
    }

    private func youTubeCaptionsAsLyrics() async -> Outcome {
        let cues = (0..<12).map { CaptionCue(start: Double($0) * 10 + 5, end: Double($0) * 10 + 9, text: "Caption line \($0)") }
        let lrc = YouTubeCaptions.lrc(from: cues)
        let expected = LRC.parse(lrc).count
        playYouTube("selftestcaptions", "Caption Song", "Someone", seconds: 150, at: 27, captions: .ready(lrc: lrc, lineCount: cues.count))
        let end = Date().addingTimeInterval(8)
        while Date() < end, controller.lines.count != expected { await settle(0.2) }
        await settle(0.4)
        defer { controller.browser.setForTesting(snapshot: nil) }
        guard controller.lines.count == expected else { return .fail("\(controller.lines.count) lines showed, expected \(expected)") }
        guard controller.status == .synced else { return .fail("the lyrics are not timed (\(controller.status))") }
        guard controller.currentText == "Caption line 2" else { return .fail("at 27 s the line is \(controller.currentText ?? "none"), expected Caption line 2") }
        guard controller.diagnosticLines().contains(where: { $0.contains("used the video's own captions") }) else {
            return .fail("the report does not say the captions were used")
        }
        return .pass("\(cues.count) captions became \(expected) timed lines, no lookup needed")
    }

    private func youTubeAlignment() async -> Outcome {
        let lines = [
            "golden rivers wander slowly homeward", "crimson lanterns flicker beyond mountains",
            "silent engines whisper through valleys", "paper kingdoms crumble under thunder",
            "winter orchards remember summer lightning", "distant harbors answer midnight signals",
            "broken compass points toward morning", "velvet shadows gather around bridges",
            "copper sunrise melts frozen windows", "restless engines dream beneath oceans",
            "marble gardens listen carefully tonight", "scarlet horizons follow wandering strangers",
        ]
        let duration = 150.0
        let lrc = lines.enumerated().map { index, text in
            let seconds = 5 + index * 10
            return String(format: "[%02d:%02d.00]%@", seconds / 60, seconds % 60, text)
        }.joined(separator: "\n")
        /// What YouTube's automatic captions look like when the song starts `shift` seconds into the video.
        func json3(shift: Double) -> String {
            var events: [[String: Any]] = []
            for (index, text) in lines.enumerated() {
                let start = (Double(5 + index * 10) + shift) * 1000
                let words = text.split(separator: " ").map(String.init)
                let segs: [[String: Any]] = words.enumerated().map { k, word in
                    var seg: [String: Any] = ["utf8": (k == 0 ? "" : " ") + word]
                    if k > 0 { seg["tOffsetMs"] = k * 450 }
                    return seg
                }
                events.append(["tStartMs": start, "dDurationMs": 4000, "segs": segs])
            }
            let data = (try? JSONSerialization.data(withJSONObject: ["events": events])) ?? Data()
            return String(decoding: data, as: UTF8.self)
        }
        let id = "selftestalign"
        let trackID = "youtube:\(id)"
        playYouTube(id, "Alignment Song", "Nobody", seconds: duration, at: 20, captions: .unavailable("self-test: no written captions"))
        defer { controller.browser.setForTesting(snapshot: nil) }
        // Let the lookup for this made-up song finish first, so it cannot replace the lyrics set below.
        let wait = Date().addingTimeInterval(30)
        while Date() < wait, controller.status == .idle || controller.status == .loading { await settle(0.25) }
        guard let record = LyricsImport.record(fromFile: lrc, title: "Alignment Song", artist: "Nobody", album: "", duration: duration) else {
            return .fail("the test lyrics could not be made")
        }

        func run(_ outcome: AlignmentCaptions) async -> (moved: Double, note: String) {
            controller.browser.setAlignmentForTesting(id: id, outcome)
            controller.applyManual(record: record)
            // Read straight away: the comparison itself runs a moment later.
            let before = controller.effectiveOffset(for: trackID)
            let end = Date().addingTimeInterval(5)
            var note = ""
            while Date() < end {
                note = controller.diagnosticLines().first { $0.hasPrefix("Lyrics alignment with the video: ") } ?? ""
                if !note.isEmpty, !note.hasSuffix("not checked yet") { break }
                await settle(0.2)
            }
            return (controller.effectiveOffset(for: trackID) - before, note)
        }

        let shifted = await run(.ready(json3: json3(shift: 8)))
        guard abs(shifted.moved - 8) < 0.3 else { return .fail("the lines moved \(shifted.moved) s, expected 8. \(shifted.note)") }
        guard shifted.note.contains("lined up with the video's captions") else { return .fail("the report says: \(shifted.note)") }

        let exact = await run(.ready(json3: json3(shift: 0)))
        guard abs(exact.moved) < 0.01 else { return .fail("lyrics already in step moved \(exact.moved) s. \(exact.note)") }
        guard exact.note.contains("already lined up") else { return .fail("the report says: \(exact.note)") }

        let none = await run(.unavailable("self-test: no automatic captions"))
        guard abs(none.moved) < 0.01 else { return .fail("lyrics moved \(none.moved) s with no captions to go by") }
        guard none.note.contains("self-test: no automatic captions") else { return .fail("the report says: \(none.note)") }

        store.prefs.youTubeAlign = false
        defer { store.prefs.youTubeAlign = true }
        let off = await run(.ready(json3: json3(shift: 8)))
        guard abs(off.moved) < 0.01 else { return .fail("the lines moved \(off.moved) s with the option off") }
        return .pass("an 8 s intro moved the lines 8 s; lyrics in step, no captions, and the option off moved nothing")
    }

    private func youTubeLookup() async -> Outcome {
        playYouTube("selftestblindinglights", "Blinding Lights", "The Weeknd", seconds: 200, at: 60, captions: .unavailable("self-test: no captions"))
        defer { controller.browser.setForTesting(snapshot: nil) }
        guard await waitForLyrics(25) else { return .fail("no lyrics were found for the video. " + lookupSummary()) }
        // The lines are shown before the lookup is over, and the report is written when it is.
        func said() -> Bool { controller.diagnosticLines().contains { $0.contains("the video's own captions were not used: self-test: no captions") } }
        let end = Date().addingTimeInterval(30)
        while Date() < end, !said() { await settle(0.25) }
        guard said() else {
            return .fail("the report does not say why the captions were not used. " + lookupSummary())
        }
        return .pass("found by name, with the reason the captions were skipped in the report")
    }

    /// A music video is the studio recording behind an intro, and sometimes with a stretch added. Captions
    /// for such a video are made up here from a real song's studio timing (22 s later, then 24.5 s later after
    /// the stretch; nothing of the lyrics is kept in the repository), and the word-timed copy of the studio
    /// recording must come out lined up with them.
    private func youTubeVideoWordTiming() async -> Outcome {
        let studioQuery = TrackQuery(title: "Blinding Lights", artist: "The Weeknd", album: "After Hours", duration: 200)
        guard let studio = try? await LRCLIBClient().get(studioQuery), let text = studio.syncedLyrics else {
            return .skip("the lyrics database did not answer, so there are no studio lines to build captions from")
        }
        let lines = LRC.parse(text).filter { !$0.text.isEmpty }
        guard lines.count >= 20 else { return .skip("the studio copy has only \(lines.count) lines") }
        let split = lines.count * 3 / 5
        let captions = lines.enumerated().map { index, line in (time: line.time + (index < split ? 22.0 : 24.5), text: line.text) }
        let lrc = captions.map { String(format: "[%02d:%05.2f]", Int($0.time) / 60, $0.time.truncatingRemainder(dividingBy: 60)) + $0.text }.joined(separator: "\n")

        playYouTube("selftestmvwords", "Blinding Lights (Official Video)", "The Weeknd", seconds: 262.5, at: 60, captions: .ready(lrc: lrc, lineCount: lines.count))
        defer { controller.browser.setForTesting(snapshot: nil) }
        let end = Date().addingTimeInterval(45)
        while Date() < end {
            let shown = controller.lines
            if !shown.isEmpty, shown.filter({ !$0.words.isEmpty }).count * 2 >= shown.count { break }
            await settle(0.3)
        }
        await settle(0.3)
        let shown = controller.lines
        let report = controller.diagnosticLines()
        guard !shown.isEmpty, shown.filter({ !$0.words.isEmpty }).count * 2 >= shown.count else {
            if report.contains(where: { $0.contains("does not line up") }) {
                return .fail("a word-timed copy was found but did not line up with the captions. " + lookupSummary())
            }
            return .skip("the word-timed sources had nothing for this song just now. " + lookupSummary())
        }
        guard report.contains(where: { $0.contains("lined up with these lyrics") }) else {
            return .fail("the report does not say the word-timed copy was lined up. " + lookupSummary())
        }

        // Each line against the caption that says the same thing.
        var wanted: [String: [Double]] = [:]
        for caption in captions { wanted[ChineseScript.matchKey(caption.text), default: []].append(caption.time) }
        var gaps: [Double] = []
        for line in shown {
            guard let times = wanted[ChineseScript.matchKey(line.text)], !times.isEmpty else { continue }
            gaps.append(times.map { abs($0 - line.time) }.min() ?? 99)
        }
        guard gaps.count * 10 >= shown.count * 6 else { return .fail("only \(gaps.count) of \(shown.count) lines could be compared with the captions") }
        let sorted = gaps.sorted()
        let median = sorted[sorted.count / 2]
        let high = sorted[min(sorted.count - 1, sorted.count * 9 / 10)]
        guard median <= 0.5, high <= 1.5 else {
            return .fail(String(format: "lines are %.2f s (middle) and %.2f s (worst tenth) from the captions", median, high))
        }
        let words = shown.filter { !$0.words.isEmpty }.count
        return .pass(String(format: "%d of %d lines carry word timing, %.2f s from the captions in the middle, %.2f s at the worst tenth, across a 22 s intro and a 2.5 s stretch", words, shown.count, median, high))
    }

    /// A real video (Jay Chou's 龍捲風 music video, whose one caption track is a written English
    /// translation) must not have that translation shown as the lyrics.
    private func youTubeTranslationIsNotLyrics() async -> Outcome {
        let id = "RPWDeLqsN0g"
        let json = #"{"ok":true,"api":true,"music":false,"id":"RPWDeLqsN0g","title":"周杰倫 Jay Chou【龍捲風 Tornado】-Official Music Video","author":"周杰倫 Jay Chou","t":40,"dur":254,"r":1,"n":1797256100000,"paused":false,"ad":false,"cat":"Music","tr":[{"lc":"en","k":""}]}"#
        controller.setDemo(false)
        app.monitor.pollingPausedForTesting = true
        app.monitor.setSnapshotForTesting(nil)
        controller.browser.setForTesting(snapshot: nil)
        await settle(0.6)
        controller.browser.readForTesting(json: json)
        await settle(0.5)
        defer { controller.browser.setForTesting(snapshot: nil) }
        guard let snap = controller.snapshot, snap.trackID == "youtube:" + id else { return .fail("the page was not taken as a song") }
        guard case .unavailable(let why) = controller.browser.captionOutcome(for: id) else {
            return .fail("the English translation was asked for as the lyrics (\(controller.browser.captionOutcome(for: id)))")
        }
        // The lookup for this song says why its captions were not used when it is done; the event log still holds
        // what earlier checks did, so only the lookup's own lines count.
        var report: [String] = []
        let end = Date().addingTimeInterval(45)
        while Date() < end {
            report = controller.diagnosticLines()
            if report.contains(where: { $0.contains("own captions as the lyrics") }) { return .fail("the captions were used as the lyrics") }
            if report.contains(where: { $0.contains("the video's own captions were not used") }) { break }
            await settle(0.3)
        }
        guard report.contains(where: { $0.contains("the video's own captions were not used") }) else {
            return .skip("the lookup for the song did not finish in time. " + lookupSummary())
        }
        let got = controller.hasLyrics
        guard got else { return .pass("the translation was left out (\(why)); no lyrics came back for the song itself just now") }
        let sung = controller.lines.map(\.text).filter { !$0.isEmpty }
        if YouTubeCaptions.isLikelyTranslation(sung, songText: "龍捲風") { return .fail("the lyrics shown are not in Chinese: " + (sung.first ?? "")) }
        return .pass("the translation was left out (\(why)); \(sung.count) lines from the song's own lyrics are shown")
    }

    /// Official music videos run longer than the studio recording (a scene before the song, a longer end), so
    /// no copy of their lyrics is as long as they are. They must still get the lyrics, moved by the extra length
    /// as a guess, and the report must say so. Two real videos: JJ Lin's 關鍵詞 (257 s; the copies of the song are
    /// about 207 s) and Jay Chou's 退後 (302 s; the copies are about 261 s, and a few say 303 s without being
    /// timed to it).
    private func youTubeVideoLongerThanRecording() async -> Outcome {
        let cases: [(id: String, title: String, author: String, seconds: Int, extra: ClosedRange<Double>)] = [
            ("YFr6p7vB9hc", "林俊傑 JJ Lin – 關鍵詞 The Key (華納 Official 高畫質 HD 官方完整版 MV)", "JJ Lin林俊傑", 257, 35...62),
            ("0-4mm0e2h44", "周杰倫 Jay Chou【退後 A Step Back】-Official Music Video", "周杰倫 Jay Chou", 302, 30...55),
        ]
        var rows: [String] = []
        for c in cases {
            let json = #"{"ok":true,"api":true,"music":false,"id":"\#(c.id)","title":"\#(c.title)","author":"\#(c.author)","t":60,"dur":\#(c.seconds),"r":1,"n":1797256100000,"paused":false,"ad":false,"cat":"Music","tr":[]}"#
            controller.setDemo(false)
            app.monitor.pollingPausedForTesting = true
            app.monitor.setSnapshotForTesting(nil)
            controller.browser.setForTesting(snapshot: nil)
            await settle(0.6)
            controller.browser.readForTesting(json: json)
            await settle(0.5)
            defer { controller.browser.setForTesting(snapshot: nil) }
            guard let snap = controller.snapshot, snap.trackID == "youtube:" + c.id else { return .fail("\(c.id): the page was not taken as a song") }
            // The lookup is done when its own lines are in the report (the event log holds older things).
            var report: [String] = []
            let end = Date().addingTimeInterval(60)
            while Date() < end {
                report = controller.diagnosticLines()
                if controller.hasLyrics, report.contains(where: { $0 == "Lyrics lookup for this song:" }) { break }
                await settle(0.4)
            }
            guard controller.hasLyrics else { return .fail("\(c.id): no lyrics were found for the video. " + lookupSummary()) }
            // The follow-up search for a copy labelled with the video's length comes a moment after the lyrics show.
            let wait = Date().addingTimeInterval(20)
            while Date() < wait, !controller.diagnosticLines().contains(where: { $0.hasPrefix("Video timing:") }) { await settle(0.4) }
            report = controller.diagnosticLines()
            guard report.contains(where: { $0.hasPrefix("Video timing:") }) else {
                return .fail("\(c.id): the lyrics came with no note that they follow the studio recording. " + lookupSummary())
            }
            let moved = controller.effectiveOffset(for: snap.trackID)
            guard c.extra.contains(moved) else {
                return .fail(String(format: "%@: the lyrics were moved %.1f s, expected %.0f to %.0f s. ", c.id, moved, c.extra.lowerBound, c.extra.upperBound) + lookupSummary())
            }
            guard controller.approximateTiming != nil else { return .fail("\(c.id): no note on the page that the timing is a guess") }
            rows.append(String(format: "%@ moved %.0f s", String(c.title.prefix(12)), moved))
        }
        return .pass(rows.joined(separator: "; "))
    }

    /// Pages of YouTube Music saved from a real browser go through the app as the browser would send them.
    private func automaticCaptions() async -> Outcome {
        // Made up, so that no database has it.
        let lines = ["the copper lantern keeps a quiet watch", "over seven boats asleep along the quay", "we wrote our winter letters on the glass", "and let the morning carry them away",
                     "turn the harbor wheel again for me", "turn the harbor wheel and let me go", "every rope remembers every hand", "every tide forgets the undertow"]
        func json(_ lines: [String]) -> String {
            let events: [[String: Any]] = lines.enumerated().map { n, text in
                let segments: [[String: Any]] = text.split(separator: " ").enumerated().map { k, word in ["utf8": (k == 0 ? "" : " ") + word, "tOffsetMs": k * 400] }
                return ["tStartMs": 12_000 + n * 9_000, "segs": segments]
            }
            return String(decoding: (try? JSONSerialization.data(withJSONObject: ["events": events])) ?? Data(), as: UTF8.self)
        }
        let id = "selftestauto"
        controller.browser.setAlignmentForTesting(id: id, .ready(json3: json(lines)))
        playYouTube(id, "Qorvane Undertow Ledger", "Nobody Yxq", seconds: 120, at: 24, captions: .unavailable("self-test: no written captions"))
        defer { controller.browser.setForTesting(snapshot: nil) }
        let end = Date().addingTimeInterval(45)
        while Date() < end, controller.status != .synced { await settle(0.3) }
        guard controller.status == .synced, controller.currentRecord?.id == AutoLyrics.recordID else {
            return .fail("the captions were not shown (\(controller.statusText)); \(controller.diagnosticLines().first { $0.hasPrefix("Automatic captions") } ?? "no note")")
        }
        guard controller.lines.map(\.text).joined(separator: " ") == lines.joined(separator: " ") else { return .fail("the captions read: \(controller.lines.map(\.text))") }
        let count = controller.lines.count
        store.prefs.youTubeAutoLyrics = false
        defer { store.prefs.youTubeAutoLyrics = true }
        let other = id + "off"
        controller.browser.setAlignmentForTesting(id: other, .ready(json3: json(lines)))
        playYouTube(other, "Qorvane Undertow Ledger", "Nobody Yxq", seconds: 120, at: 24, captions: .unavailable("self-test: no written captions"))
        let until = Date().addingTimeInterval(30)
        while Date() < until, controller.status == .idle || controller.status == .loading { await settle(0.3) }
        await settle(1.5)
        guard controller.status == .notFound else { return .fail("with the switch off it still says \(controller.statusText)") }
        return .pass("\(count) lines from the captions; none with the switch off")
    }

    /// The words themselves cannot be heard on a test machine: what is heard is handed over.
    private func heardInLongVideo() async -> Outcome {
        let id = "heardmix001", video = "youtube:" + id
        controller.setDemo(false)
        app.monitor.pollingPausedForTesting = true
        app.monitor.setSnapshotForTesting(nil)
        let browser = controller.browser
        defer { browser.forgetHeardSongs(); browser.setForTesting(snapshot: nil) }
        func read(at second: Double) async {
            browser.readForTesting(json: #"{"ok":true,"api":true,"music":true,"id":"\#(id)","title":"Nobody's Evening Mix","author":"Nobody","t":\#(second),"dur":3300,"r":1,"n":1797256022389,"paused":false,"ad":false,"mt":"Nobody's Evening Mix","mb":"Nobody • 27 views","tr":[]}"#)
            await settle(0.4)
        }
        await read(at: 30)
        guard controller.snapshot?.trackID == video else { return .fail("the long video was not taken: \(controller.snapshot?.trackID ?? "nothing")") }
        let song = browser.addHeardSong(HeardSpan(start: 600, end: 867, title: "Yellow", artist: "Coldplay"), to: id)
        await read(at: 640)
        guard let now = controller.snapshot, now.trackID == song, now.title == "Yellow", abs(now.position - 40) < 2 else {
            return .fail("the song was not shown at its place: \(controller.snapshot.map { "\($0.trackID) at \($0.position)" } ?? "nothing")")
        }
        guard await waitForLyrics(25) else { return .fail("no lyrics for it (\(controller.statusText))") }
        let lines = controller.lines.count
        await read(at: 900)
        guard controller.snapshot?.trackID == video else { return .fail("the video did not come back after the song") }
        browser.forgetHeardSongs(song)
        await read(at: 650)
        guard controller.snapshot?.trackID == video else { return .fail("it was still there after it was taken back") }
        return .pass("\(lines) lines at its place in the video")
    }

    private func youTubeMusicPages() async -> Outcome {
        var table: [String] = []
        var problems: [String] = []
        var found = 0
        var withWords = 0
        var required = 0
        for page in YouTubeMusicFixtures.pages {
            controller.setDemo(false)
            app.monitor.pollingPausedForTesting = true
            app.monitor.setSnapshotForTesting(nil)
            controller.browser.setForTesting(snapshot: nil)
            await settle(0.6)
            controller.browser.readForTesting(json: YouTubeMusicFixtures.json(of: page, at: 60))
            await settle(0.3)
            var row = page.name + ": "
            guard let snap = controller.snapshot, snap.trackID == "youtube:" + page.id else {
                row += "the app did not take the page as a song"
                if page.required || page.needsLyrics { problems.append(page.name + ": not taken as a song") }
                table.append(row)
                continue
            }
            row += "read as \"\(snap.title)\" by \"\(snap.artist)\", \(Int(snap.duration)) s"
            if let want = page.expect, snap.title != want.title || snap.artist != want.artist {
                row += " (expected \"\(want.title)\" by \"\(want.artist)\")"
                problems.append(page.name + ": read as " + snap.title + " by " + snap.artist)
            }
            let got = await waitForLyrics(25)
            let report = controller.diagnosticLines()
            let copy = report.first { $0.hasPrefix("Lyrics copy:") } ?? "no lyrics copy"
            let span = report.first { $0.hasPrefix("Lyrics span:") } ?? ""
            if got {
                found += 1
                if copy.contains("with the time of every word") { withWords += 1 }
                row += "; \(controller.lines.count) lines; " + copy.replacingOccurrences(of: "Lyrics copy: ", with: "") + "; " + span.replacingOccurrences(of: "Lyrics span: ", with: "")
                if let first = controller.lines.first(where: { !Self.looksLikeCredit($0.text) }), first.time > 90 {
                    row += " (first line late)"
                    if page.required { problems.append(page.name + ": first line at \(Int(first.time)) s") }
                }
                if let last = controller.lines.last, last.time > snap.duration + 5 {
                    row += " (last line after the end)"
                    if page.required { problems.append(page.name + ": last line at \(Int(last.time)) s of \(Int(snap.duration))") }
                }
            } else {
                row += "; no lyrics (\(controller.statusText))"
                if page.required || page.needsLyrics { problems.append(page.name + ": no lyrics") }
            }
            if page.required { required += 1 }
            table.append(row)
        }
        controller.browser.setForTesting(snapshot: nil)
        notes.append("YouTube Music pages:<br>" + table.joined(separator: "<br>"))
        print(table.joined(separator: "\n"))
        if found == 0 && !table.contains(where: { $0.contains("read as") }) { return .fail("no page was taken as a song") }
        if found == 0 { return .skip("no lyrics came back for any page; the lyrics servers may not be reachable from here") }
        guard problems.isEmpty else { return .fail(problems.joined(separator: "; ") + ". " + table.joined(separator: " // ")) }
        return .pass("\(found) of \(YouTubeMusicFixtures.pages.count) real pages got lyrics, \(withWords) with the time of every word (\(required) required)")
    }

    /// A song from another music site comes through as an ordinary song: found by its name and length.
    private func webPlayerLookup() async -> Outcome {
        let site = "music.amazon.com"
        controller.setDemo(false)
        app.monitor.pollingPausedForTesting = true
        app.monitor.setSnapshotForTesting(nil)
        controller.browser.setForTesting(
            snapshot: PlaybackSnapshot(
                trackID: "web:\(site):Blinding Lights|The Weeknd", title: "Blinding Lights", artist: "The Weeknd", album: "After Hours", duration: 200,
                artworkURL: nil, isPlaying: true, position: 60, sampledAt: ProcessInfo.processInfo.systemUptime
            ),
            outcome: nil
        )
        defer { controller.browser.setForTesting(snapshot: nil) }
        guard await waitForLyrics(25) else { return .fail("no lyrics were found for a song from a music site. " + lookupSummary()) }
        guard controller.snapshot?.trackID.hasPrefix("web:") == true else { return .fail("the song is not the one from the music site: \(controller.snapshot?.trackID ?? "none")") }
        return .pass("a song from a music site is looked up by its name and length like any other")
    }

    // MARK: Plumbing

    /// What an update does to the app it downloads, done to this one: zip it as the release does,
    /// unpack it as the updater does, and run the signature check on the copy.
    private func updateVerification() async throws -> Outcome {
        guard AppReplacer.isRealBundle else { return .skip("not running from a built app") }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("LyricBarSelfTestZip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let zip = work.appendingPathComponent("update.zip")
        let make = Process()
        make.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        make.arguments = ["-c", "-k", "--keepParent", Bundle.main.bundleURL.path, zip.path]
        try make.run()
        make.waitUntilExit()
        guard make.terminationStatus == 0 else { return .fail("the app could not be zipped") }
        let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
        try await Updater.unzip(zip, to: unpacked)
        let copy = unpacked.appendingPathComponent(Bundle.main.bundleURL.lastPathComponent)
        try await Updater.verifySignature(of: copy)
        return .pass("the unpacked copy's signature is whole and names LyricBar")
    }

    private func check(_ area: String, _ name: String, _ body: () async throws -> Outcome) async {
        let outcome: Outcome
        do { outcome = try await body() } catch { outcome = .fail("threw \(error)") }
        rows.append(Row(area: area, name: name, outcome: outcome))
        print("[\(outcome.label)] \(area): \(name): \(outcome.detail)")
        fflush(stdout)
    }

    private func settle(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func finish(took: TimeInterval) {
        let failed = rows.filter { if case .fail = $0.outcome { return true } else { return false } }.count
        let passed = rows.filter { if case .pass = $0.outcome { return true } else { return false } }.count
        let skipped = rows.count - failed - passed

        var text = "# LyricBar self-test\n\n"
        text += notes.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        text += "**\(passed) passed, \(failed) failed, \(skipped) skipped** in \(Int(took)) s\n\n"
        text += "| Result | Area | Check | Detail |\n|---|---|---|---|\n"
        for row in rows {
            let detail = row.outcome.detail.replacingOccurrences(of: "\n", with: "<br>").replacingOccurrences(of: "|", with: "/")
            text += "| \(row.outcome.label) | \(row.area) | \(row.name) | \(detail) |\n"
        }
        try? text.write(to: reportURL, atomically: true, encoding: .utf8)
        print("\n" + text)
        fflush(stdout)
        exit(failed == 0 ? 0 : 1)
    }

    // MARK: Launch

    private func launchWithNothingPlaying() async -> Outcome {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: MusicApp.spotify.bundleID).isEmpty
            || !NSRunningApplication.runningApplications(withBundleIdentifier: MusicApp.appleMusic.bundleID).isEmpty {
            return .skip("a music app is running on this machine")
        }
        store.prefs.showOverlay = true
        let begin = ProcessInfo.processInfo.systemUptime
        var hint: String?
        var firstVisible = false
        var hiddenAfter: Double?
        while ProcessInfo.processInfo.systemUptime - begin < 45 {
            let visible = app.overlay?.window.isVisible == true
            if hint == nil, let text = controller.setupHint { hint = text; firstVisible = visible }
            if hint != nil, !visible, hiddenAfter == nil { hiddenAfter = ProcessInfo.processInfo.systemUptime - begin }
            if hiddenAfter != nil { break }
            await settle(0.25)
        }
        guard let hint else { return .fail("no hint was ever shown while nothing played") }
        guard firstVisible else { return .fail("the hint \"\(hint)\" existed but the window was not on screen") }
        guard let hiddenAfter else { return .fail("the window was still up after 45 s with nothing playing") }
        return .pass("hint \"\(hint)\", window hid itself after \(String(format: "%.0f", hiddenAfter)) s")
    }

    // MARK: Lyrics

    /// Watches the lines change for nine seconds and says how late each was shown.
    private func lineTiming(label: String) async -> Outcome {
        if label == "demo song" {
            controller.setDemo(true)
            await settle(1.2)
        }
        guard controller.hasLyrics, !controller.lines.isEmpty else { return .fail("\(label) has no lyrics (status \(controller.statusText))") }
        var last = controller.currentIndex
        var late: [Double] = []
        var backwards = 0
        var wrongText: [String] = []
        let end = Date().addingTimeInterval(9)
        while Date() < end {
            await settle(0.004)
            let index = controller.currentIndex
            guard index != last else { continue }
            if let to = index, let snap = controller.snapshot, controller.lines.indices.contains(to) {
                let now = ProcessInfo.processInfo.systemUptime
                let position = snap.position(at: now) - controller.effectiveOffset(for: snap.trackID)
                if let from = last, to < from { backwards += 1 } else { late.append(position - controller.lines[to].time) }
                // The top bar and the lock screen read the line and the next one from the shared list.
                let line = controller.lines[to].text
                if !line.isEmpty, controller.currentText != line { wrongText.append("line \(to + 1) shows \(controller.currentText ?? "nothing")") }
                if controller.lines.indices.contains(to + 1) {
                    let following = controller.lines[to + 1].text
                    let expected = following.isEmpty ? "♪" : following
                    // A ♪ may stand between the two lines when the gap is long, which it is not in the demo.
                    if !line.isEmpty, controller.nextText != expected { wrongText.append("after line \(to + 1) comes \(controller.nextText ?? "nothing")") }
                }
            }
            last = index
        }
        guard late.count >= 2 else { return .fail("lines advanced only \(late.count) time(s) in 9 s") }
        let worst = late.max() ?? 0
        let early = late.min() ?? 0
        let mean = late.reduce(0, +) / Double(late.count)
        let detail = String(format: "%d line changes, shown %.0f ms late on average, worst %.0f ms, earliest %.0f ms", late.count, mean * 1000, worst * 1000, early * 1000)
        if worst > 0.25 { return .fail(detail + " (more than 250 ms)") }
        if backwards > 0 { return .fail(detail + ", and the line went backwards \(backwards) time(s)") }
        if let wrong = wrongText.first, label == "demo song" { return .fail(detail + ", and " + wrong) }
        return .pass(detail)
    }

    private func diagnostics() async -> Outcome {
        controller.setDemo(true)
        await settle(0.5)
        app.copyDiagnostics()
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        let wanted = ["Music app:", "Playing:", "Lyrics:", "Lyric clock:", "Window watch:"]
        let missing = wanted.filter { !text.contains($0) }
        guard missing.isEmpty else { return .fail("report lacks: \(missing.joined(separator: ", "))") }
        return .pass("\(text.split(separator: "\n").count) lines copied")
    }

    /// Looks real songs up on LRCLIB (and NetEase for Chinese ones LRCLIB lacks), and for the
    /// Chinese ones compares every copy LRCLIB holds, to see whether copies disagree on timing.
    private func lookups() async -> Outcome {
        let songs: [(title: String, artist: String, seconds: Double)] = [
            ("Blinding Lights", "The Weeknd", 200),
            ("Shape of You", "Ed Sheeran", 234),
            ("Someone Like You", "Adele", 285),
            ("Bohemian Rhapsody", "Queen", 355),
            ("晴天", "周杰倫", 269),
            ("告白氣球", "周杰倫", 215),
            ("稻香", "周杰倫", 223),
            ("七里香", "周杰倫", 299),
            ("小幸運", "田馥甄", 264),
            ("演員", "薛之謙", 261),
            ("光年之外", "G.E.M. 鄧紫棋", 235),
            ("突然好想你", "五月天", 263),
        ]
        let provider = LyricsProvider()
        let netease = NetEaseSource()
        var table: [String] = []
        var timed = 0
        var reached = 0
        for song in songs {
            let query = TrackQuery(title: song.title, artist: song.artist, album: "", duration: song.seconds)
            var line = "\(song.title) / \(song.artist) (\(Int(song.seconds)) s): "
            var traceNote = ""
            do {
                let result = try await provider.lookup(query, extra: netease)
                reached += 1
                traceNote = result.trace.filter { $0.contains("compared") || $0.contains("agree") || $0.contains("closer") }
                    .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " | ")
                if let record = result.record {
                    let source = LyricSourceName.name(forRecordID: record.id)
                    let length = record.duration.map { "\(Int($0.rounded())) s" } ?? "unknown length"
                    let spans = Lyrics.make(from: record, duration: song.seconds, allowUnsynced: false)
                    if record.hasSynced, let lyrics = spans, let first = lyrics.lines.first(where: { !Self.looksLikeCredit($0.text) }), let last = lyrics.lines.last {
                        timed += 1
                        line += "\(source), \(length), first line at \(String(format: "%.1f", first.time)) s, last at \(String(format: "%.0f", last.time)) s"
                    } else {
                        line += "\(source), \(length), not timed"
                    }
                } else {
                    line += "nothing found" + (result.failure.map { " (\($0))" } ?? "")
                }
            } catch {
                line += "lookup failed: \(error.localizedDescription)"
            }
            if !traceNote.isEmpty { line += "; timing check: \(traceNote)" }
            if ChineseScript.containsHan(song.title) {
                line += await Self.copiesNote(title: song.title, artist: song.artist, seconds: song.seconds)
            }
            table.append(line)
        }
        notes.append("Lookups:<br>" + table.joined(separator: "<br>"))
        print(table.joined(separator: "\n"))
        if reached == 0 { return .skip("could not reach the lyrics servers from here") }
        if timed < songs.count * 2 / 3 { return .fail("timed lyrics for only \(timed) of \(songs.count) songs; see the notes above") }
        return .pass("timed lyrics for \(timed) of \(songs.count) songs")
    }

    /// Looks real songs up on Kugou: its lyrics should time every word, and a song LRCLIB has
    /// timed by line should be swapped for the word-timed copy when the two agree.
    private func kugouWords() async -> Outcome {
        let songs: [(title: String, artist: String, seconds: Double)] = [
            ("Blinding Lights", "The Weeknd", 200),
            ("Shape of You", "Ed Sheeran", 234),
            ("Anti-Hero", "Taylor Swift", 201),
            ("Dynamite", "BTS", 199),
            ("夜に駆ける", "YOASOBI", 261),
            ("晴天", "周杰伦", 269),
        ]
        let kugou = KugouSource()
        let provider = LyricsProvider()
        var table: [String] = []
        var withWords = 0
        var upgraded = 0
        var reached = 0
        for song in songs {
            let query = TrackQuery(title: song.title, artist: song.artist, album: "", duration: song.seconds)
            var line = "\(song.title) / \(song.artist): "
            guard let record = await kugou.find(query) else { table.append(line + "nothing from Kugou"); continue }
            reached += 1
            let lines = LRC.parse(record.syncedLyrics ?? "")
            let words = lines.filter { !$0.words.isEmpty }.count
            if WordTimingUpgrade.hasWords(record) { withWords += 1 }
            line += "\(lines.count) lines, \(words) with word timing, first: \(lines.first?.text.prefix(40) ?? "")"
            if let result = try? await provider.lookup(query, extra: nil, words: kugou), let used = result.record {
                let name = LyricSourceName.name(forRecordID: used.id)
                if name == "Kugou" { upgraded += 1 }
                line += "; with LRCLIB first: \(name), \(result.trace.last.map { $0.trimmingCharacters(in: .whitespaces) } ?? "")"
            }
            table.append(line)
        }
        notes.append("Kugou:<br>" + table.joined(separator: "<br>"))
        print(table.joined(separator: "\n"))
        if reached == 0 { return .skip("could not reach Kugou from here") }
        if withWords < songs.count / 2 { return .fail("word timing for only \(withWords) of \(songs.count) songs; see the notes above") }
        return .pass("word timing for \(withWords) of \(songs.count) songs; \(upgraded) swapped in for LRCLIB's line-timed copy")
    }

    /// AMLL TTML DB over the real network: the index is downloaded and searched, a lyric file fetched and read. Songs
    /// it has are found (one by Spotify's number, others by name in either Chinese script); a song it does not have
    /// finds nothing, which is the check that a name alone never gives another song's lyrics. Only times are printed.
    private func amllWords() async -> Outcome {
        let wanted: [(title: String, artist: String, seconds: Double, id: String)] = [
            ("晴天", "周杰伦", 269, "0F02KChKwbcQ3tk4q1YxLH"),
            ("晴天", "周杰倫", 269, ""),
            ("Blinding Lights", "The Weeknd", 200, ""),
        ]
        let source = AMLLSource(store: AMLLIndexStore())
        var table: [String] = []
        var found = 0
        for song in wanted {
            let query = TrackQuery(title: song.title, artist: song.artist, album: "", duration: song.seconds, spotifyID: song.id)
            var line = "\(song.title) / \(song.artist)\(song.id.isEmpty ? "" : " (by Spotify's number)"): "
            guard let record = await source.find(query) else { table.append(line + "nothing"); continue }
            let lines = LRC.parse(record.syncedLyrics ?? "")
            let words = lines.filter { !$0.words.isEmpty }.count
            guard !lines.isEmpty, words * 2 >= lines.count else { return .fail(line + "\(words) of \(lines.count) lines with word timing") }
            found += 1
            line += "\(lines.count) lines, \(words) with word timing, first at \(String(format: "%.1f", lines.first?.time ?? 0)) s, last at \(String(format: "%.1f", lines.last?.time ?? 0)) s"
            table.append(line)
        }
        // With Spotify's number, the hand-timed lyrics are used before LRCLIB's, which has several copies of this song
        // that disagree about where the first line is.
        let spotifySong = TrackQuery(title: "晴天", artist: "周杰伦", album: "叶惠美", duration: 269, spotifyID: "0F02KChKwbcQ3tk4q1YxLH")
        if let result = try? await LyricsProvider().lookup(spotifySong, first: source), let used = result.record {
            let name = LyricSourceName.name(forRecordID: used.id)
            table.append("with LRCLIB too: \(name)")
            if name != "AMLL TTML DB" { return .fail("LRCLIB's copy was used instead of the hand-timed one: \(name)") }
        }
        // A song that is not in the library, and an artist that is wrong for one that is.
        let strangers: [TrackQuery] = [
            TrackQuery(title: "Not A Real Song Title 7731", artist: "Nobody In Particular", album: "", duration: 199),
            TrackQuery(title: "晴天", artist: "Someone Else", album: "", duration: 269),
        ]
        for query in strangers {
            if let record = await source.find(query) {
                return .fail("\(query.title) / \(query.artist) should find nothing, but got #\(record.id)")
            }
            table.append("\(query.title) / \(query.artist): nothing, as expected")
        }
        notes.append("AMLL TTML DB:<br>" + table.joined(separator: "<br>"))
        print(table.joined(separator: "\n"))
        if found == 0 { return .skip("could not read the index or a lyric file from here") }
        if found < wanted.count { return .fail("\(found) of \(wanted.count) songs found; see the notes above") }
        return .pass("\(found) of \(wanted.count) songs found with word timing; a stranger and a wrong artist found nothing")
    }

    /// Looks up music videos the way the YouTube option does: the video is longer than the song, so the lyrics
    /// are the studio recording's and any word-timed copy has to be put onto them. The first is a real video
    /// (its length came from a user's diagnostics); the others use a length a music video might have.
    private func videoLookups() async -> Outcome {
        let videos: [(title: String, artist: String, seconds: Double)] = [
            ("退後", "周杰倫", 302),
            ("晴天", "周杰倫", 299),
            ("小幸運", "田馥甄", 284),
            ("Blinding Lights", "The Weeknd", 262),
            ("Dynamite", "BTS", 224),
            // LRCLIB has nothing for it; Kugou has the studio recording (270 s) and a live one (about 255 s).
            ("租购", "薛之谦", 256),
        ]
        let provider = LyricsProvider()
        let sources: [any FallbackLyricsSource] = [KugouSource(), BetterLyricsSource()]
        var table: [String] = []
        var found = 0
        var reached = 0
        for video in videos {
            let query = TrackQuery(title: video.title, artist: video.artist, album: "", duration: video.seconds)
            var line = "\(video.title) / \(video.artist) (video \(Int(video.seconds)) s): "
            do {
                let result = try await provider.lookup(query, extra: nil, words: sources[0], moreWords: Array(sources.dropFirst()), isVideo: true)
                reached += 1
                if let record = result.record, record.hasSynced {
                    found += 1
                    let lines = LRC.parse(record.syncedLyrics ?? "")
                    let wordTimed = lines.filter { !$0.words.isEmpty }.count
                    let first = lines.first(where: { !Self.looksLikeCredit($0.text) })?.time ?? 0
                    let opening = lines.prefix(5).map { String(format: "%.1f", $0.time) }.joined(separator: ", ")
                    let closing = lines.last.map { String(format: "%.1f", $0.time) } ?? "-"
                    line += "[#\(record.id); line times \(opening) ... \(closing)] "
                    line += "\(LyricSourceName.name(forRecordID: record.id)), copy length \(record.duration.map { "\(Int($0.rounded())) s" } ?? "unknown"), "
                        + "\(lines.count) lines, \(wordTimed) with word timing, first at \(String(format: "%.1f", first)) s"
                    if let estimate = await provider.studioEstimate(for: record, query: query) {
                        line += ", studio recording \(Int(estimate.studioLength)) s so the lyrics start \(Int(estimate.extra)) s later"
                    }
                } else {
                    line += "no timed lyrics" + (result.failure.map { " (\($0))" } ?? "")
                }
                let steps = result.trace.map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { $0.contains("word") || $0.contains("Kugou") || $0.contains("Better") || $0.contains("studio") || $0.contains("agree") }
                if !steps.isEmpty { line += "; " + steps.joined(separator: " | ") }
            } catch {
                line += "lookup failed: \(error.localizedDescription)"
            }
            table.append(line)
        }
        // A video whose title is written to catch the eye: with the music section naming the song, and with the title alone.
        let eyeCatcher = "只有原唱才能超越原唱！盗墓笔记·十年人间，李常超的戏腔螺旋升天！"
        let listing = [ShelfSong(title: "盗墓笔记·十年人间", artist: "李常超")]
        let eyeCatching: [(label: String, shelf: [ShelfSong])] = [("with the music section", listing), ("title only", [])]
        var eyeCatchingFound = 0
        var creditsLeftIn: [String] = []
        for variant in eyeCatching {
            let text = YouTubeTitle.VideoText(title: eyeCatcher, channel: "中华民族", music: variant.shelf)
            var guess = YouTubeTitle.parse(title: eyeCatcher, channel: "中华民族")
            if let listed = YouTubeTitle.listedSong(variant.shelf, title: eyeCatcher, channel: "中华民族", category: nil, duration: 269, parsed: guess) { guess = listed }
            if guess.artist.isEmpty { guess.artist = YouTubeTitle.cleanChannel("中华民族") }
            let query = TrackQuery(title: guess.title, artist: guess.artist, album: "", duration: 269)
            var line = "eye-catching title, \(variant.label), read as \"\(guess.title)\" by \"\(guess.artist)\" (video 269 s): "
            do {
                var result = try await provider.lookup(query, extra: nil, words: sources[0], moreWords: Array(sources.dropFirst()), isVideo: true)
                reached += 1
                if result.record?.hasSynced != true, result.failure == nil {
                    let again = try await provider.lookupVideo(text, duration: 269, tried: [query, query.cleaned()])
                    result.trace += again.trace
                    if let record = again.record {
                        result.record = record
                        result.studioOnly = again.studioOnly
                        let known = Set(result.candidates.map(\.id))
                        result.candidates += again.candidates.filter { !known.contains($0.id) }
                        if record.hasSynced, !WordTimingUpgrade.hasWords(record) {
                            let moved = await provider.shiftedWordCopy(for: record, query: query, seen: result.candidates, sources: sources, alsoAsPlaying: true)
                            result.trace += moved.trace
                            if let better = moved.record { result.record = better }
                        }
                    }
                }
                if let record = result.record, record.hasSynced {
                    eyeCatchingFound += 1
                    let lines = LRC.parse(record.syncedLyrics ?? "")
                    let wordTimed = lines.filter { !$0.words.isEmpty }.count
                    let opening = lines.prefix(4).map { String(format: "%.1f", $0.time) }.joined(separator: ", ")
                    // "作词：…", "作曲：…" at the very top are credits, not something sung.
                    if lines.prefix(4).contains(where: { $0.time < 6 && ($0.text.contains("\u{FF1A}") || $0.text.hasPrefix("作词") || $0.text.hasPrefix("作曲")) }) {
                        creditsLeftIn.append(variant.label)
                    }
                    line += "[#\(record.id); line times \(opening) ...] \(LyricSourceName.name(forRecordID: record.id)), copy length "
                        + "\(record.duration.map { "\(Int($0.rounded())) s" } ?? "unknown"), \(lines.count) lines, \(wordTimed) with word timing"
                        + (result.studioOnly ? ", the studio recording's timing" : "")
                } else {
                    line += "no timed lyrics" + (result.failure.map { " (\($0))" } ?? "")
                }
                let steps = result.trace.map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { $0.contains("found") || $0.contains("studio") || $0.contains("word") }
                if !steps.isEmpty { line += "; " + steps.prefix(4).joined(separator: " | ") }
            } catch {
                line += "lookup failed: \(error.localizedDescription)"
            }
            table.append(line)
        }
        notes.append("Music videos:<br>" + table.joined(separator: "<br>"))
        print(table.joined(separator: "\n"))
        if reached == 0 { return .skip("could not reach the lyrics servers from here") }
        if !creditsLeftIn.isEmpty { return .fail("the credits (who wrote or mixed the song) came through as sung lines for the eye-catching title (\(creditsLeftIn.joined(separator: ", ")))") }
        return .pass("timed lyrics for \(found) of \(videos.count) videos and \(eyeCatchingFound) of \(eyeCatching.count) with an eye-catching title; see the notes for each one's word timing")
    }

    /// Credit lines such as "作词 : …" that many Chinese files start with.
    private static func looksLikeCredit(_ text: String) -> Bool {
        text.contains(":") || text.contains("：")
    }

    /// How the copies LRCLIB holds for a song agree about when the first sung line starts.
    private static func copiesNote(title: String, artist: String, seconds: Double) async -> String {
        guard let records = try? await LRCLIBClient().search(title: title, artist: artist) else { return "; copies: search failed" }
        var starts: [String: Int] = [:]
        var counted = 0
        for record in records where record.hasSynced {
            guard let duration = record.duration, abs(duration - seconds) <= 10 else { continue }
            let lines = LRC.parse(record.syncedLyrics ?? "")
            guard let first = lines.first(where: { !looksLikeCredit($0.text) && !$0.text.isEmpty }) else { continue }
            starts[String(format: "%.1f", (first.time * 2).rounded() / 2), default: 0] += 1
            counted += 1
        }
        guard counted > 0 else { return "; copies: none within 10 s of that length" }
        let spread = starts.sorted { $0.key < $1.key }.map { "\($0.key) s x\($0.value)" }.joined(separator: ", ")
        return "; \(counted) copies within 10 s of that length, first sung line at: \(spread)"
    }

    // MARK: Windows

    private func topBarWindow() async -> Outcome {
        controller.setDemo(true)
        store.prefs.topBarOnlyWhenMenuBarHidden = false
        store.prefs.showTopBar = true
        await settle(1.5)
        let visible = app.testingWindows.topBar?.isVisible == true
        // It lives in the system layer above every Space (full-screen ones too), when macOS has that layer.
        let layerReady = LockScreenSpace.shared.prepare()
        let inLayer = app.testingWindows.topBar?.level == .inLockScreenSpace
        let drawn = app.testingWindows.topBar.map { WindowProbe.isOnScreen($0) } ?? false
        // While the Mac is locked the bar steps out of the way of the lock screen, and comes back.
        _ = app.simulateLockForTesting(true)
        await settle(1.0)
        let hiddenWhenLocked = app.testingWindows.topBar?.isVisible != true
        _ = app.simulateLockForTesting(false)
        await settle(1.0)
        let backAfterUnlock = app.testingWindows.topBar?.isVisible == true
        // While the full-screen lyrics are open the bar has nothing to add, and it comes back when they close.
        if app.fullScreen?.isShowing == true { app.toggleFullScreen(); await settle(1.0) }
        app.toggleFullScreen()
        await settle(1.5)
        let hiddenInFullScreen = app.fullScreen?.isShowing == true && app.testingWindows.topBar?.isVisible != true
        app.toggleFullScreen()
        await settle(1.5)
        let backAfterFullScreen = app.fullScreen?.isShowing != true && app.testingWindows.topBar?.isVisible == true
        store.prefs.showTopBar = false
        await settle(0.6)
        let gone = app.testingWindows.topBar?.isVisible != true
        guard visible else { return .fail("not on screen with the switch on (and \"only when the menu bar is hidden\" off)") }
        guard gone else { return .fail("still on screen with the switch off") }
        if layerReady, !inLayer { return .fail("the system layer is ready (\(LockScreenSpace.shared.status)) but the top bar is not in it (level \(app.testingWindows.topBar?.level.rawValue ?? 0))") }
        guard hiddenWhenLocked else { return .fail("still showing while the Mac is locked") }
        guard backAfterUnlock else { return .fail("did not come back after unlocking") }
        guard hiddenInFullScreen else { return .fail("still showing while the full-screen lyrics are open") }
        guard backAfterFullScreen else { return .fail("did not come back after the full-screen lyrics closed") }
        return .pass("shows with its switch and hides without it; \(inLayer ? "in the system layer" : "ordinary window level (layer: \(LockScreenSpace.shared.status))"), drawn by the system: \(drawn ? "yes" : "no"); steps aside while locked and while the full-screen lyrics are open")
    }

    private func islandWindow() async -> Outcome {
        let before = store.prefs
        defer { store.prefs = before }
        controller.setDemo(true)
        store.prefs.show(.strip, true)
        store.prefs.show(.island, true)
        await settle(1.5)
        guard store.prefs.shows(.island), !store.prefs.shows(.strip) else { return .fail("turning it on did not turn the strip off") }
        guard !store.prefs.topBarOnlyWhenMenuBarHidden else { return .fail("it waits for the menu bar to hide") }
        guard app.testingWindows.topBar?.isVisible == true else { return .fail("not on screen with its switch on") }
        let pieces = controller.islandPieces
        guard pieces.contains(where: { $0.isNow && !$0.text.isEmpty }), Set(pieces.map(\.isLeft)).count == pieces.count else { return .fail("it has nothing to say: \(pieces)") }
        // Left, right, left, right (a break, 4, has the side of the line before it), and every line stays on the side where it waited.
        let title = IslandPiece(id: -1, text: "Song", isLeft: true, isNow: true)
        let steps = (-1...6).map { IslandPiece.around($0, texts: (0...6).map { "Line \($0)" }, isNote: { $0 == 4 }, title: title, takesTurns: true) }
        let sides = steps.map { $0.first { $0.isNow }?.isLeft == true ? "L" : "R" }.joined()
        guard sides == "LRLRLLRL" else { return .fail("the lines do not take turns: \(sides)") }
        for (a, b) in zip(steps, steps.dropFirst()) {
            for piece in a { if let later = b.first(where: { $0.id == piece.id }), later.isLeft != piece.isLeft { return .fail("line \(piece.id) changed sides") } }
        }
        let wide: CGFloat = 1512
        func island(_ pieces: [IslandPiece], _ longest: String) -> IslandShape {
            IslandBar(p: store.prefs, pieces: pieces, metrics: TopBarMetrics(leftWidth: 663, gap: 186, hasNotch: true, height: 32), longest: longest).shape
        }
        let widths = Set(steps.map { island($0, "The longest line of the song").left })
        guard widths.count == 1 else { return .fail("its outline changes from line to line: \(widths)") }
        let shape = island(pieces, controller.longestLine)
        let all = shape.left + shape.gap + shape.right
        guard all < wide * 0.85, max(shape.left, shape.right) > 28 else { return .fail("it is \(Int(all)) pt wide on a screen of \(Int(wide))") }
        store.prefs.show(.island, false)
        await settle(0.6)
        guard app.testingWindows.topBar?.isVisible != true else { return .fail("still on screen with its switch off") }
        // Trying the island and going back must leave the strip as it was: 0.7.70 hid it behind the menu bar.
        for hidden in [false, true] {
            store.prefs.show(.strip, true)
            store.prefs.topBarOnlyWhenMenuBarHidden = hidden
            store.prefs.show(.island, true)
            store.prefs.show(.strip, true)
            guard store.prefs.topBarOnlyWhenMenuBarHidden == hidden else { return .fail("trying the island changed when the strip appears") }
        }
        store.prefs.topBarOnlyWhenMenuBarHidden = false
        await settle(1)
        guard app.testingWindows.topBar?.isVisible == true else { return .fail("the strip is not on screen after going back to it") }
        func opened(_ json: String) -> Bool? { try? JSONDecoder().decode(Preferences.self, from: Data(json.utf8)).topBarOnlyWhenMenuBarHidden }
        let saved = #""showTopBar":true,"showOverlay":false,"topBarOnlyWhenMenuBarHidden":true"#
        guard opened("{\(saved),\"topBarStyle\":\"strip\"}") == false else { return .fail("a strip that 0.7.70 hid stays hidden") }
        guard opened("{\(saved)}") == true else { return .fail("a strip that somebody wants in full-screen apps only is shown always") }
        return .pass("shows and hides with its switch, takes the place of the strip and gives it back as it was, and is \(Int(all)) pt wide on a screen of \(Int(wide))")
    }

    /// Clicks the empty middle of a drop-down's row, far from its title and its arrow.
    private func groupClick() async -> Outcome {
        final class Seen { var open = false }
        let seen = Seen()
        let size = NSSize(width: 560, height: 260)
        let view = CollapsibleSection("Group") {
            Color.clear.frame(height: 80)
                .onAppear { seen.open = true }
                .onDisappear { seen.open = false }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func click(fromTop: CGFloat) async {
            let point = NSPoint(x: size.width / 2, y: size.height - fromTop)
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(
                    with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0
                ) { window.sendEvent(event) }
                await settle(0.08)
            }
            await settle(0.7)
        }
        await settle(0.4)
        await click(fromTop: 200)
        guard !seen.open else { return .fail("a click below the row opened it") }
        await click(fromTop: 20)
        guard seen.open else { return .fail("a click in the middle of the row did nothing") }
        await click(fromTop: 20)
        guard !seen.open else { return .fail("a second click did not close it") }
        return .pass("opened and closed by clicks in the empty middle of the row")
    }

    private func wordModes() async -> Outcome {
        controller.setDemo(true)
        store.prefs.topBarOnlyWhenMenuBarHidden = false
        store.prefs.showTopBar = true
        var seen = 0
        for mode in TopBarWordMode.allCases {
            store.prefs.topBarWordMode = mode
            await settle(0.5)
            var progress = controller.topBarProgress() != nil
            var tries = 0
            // The demo song has a blank line that lasts four seconds, so wait longer than that.
            while !progress, tries < 16 { await settle(0.4); progress = controller.topBarProgress() != nil; tries += 1 }
            if progress { seen += 1 }
        }
        store.prefs.topBarWordMode = .off
        store.prefs.showTopBar = false
        guard seen == TopBarWordMode.allCases.count else { return .fail("the top bar had no line progress in \(TopBarWordMode.allCases.count - seen) mode(s)") }
        return .pass("\(seen) modes drew")
    }

    /// The share of one processor core the app uses while it does what it does all day.
    private func work(seconds: Double) async -> Outcome {
        func used() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        }
        let before = store.prefs
        controller.sampleKeepsToSettings = true
        defer {
            store.prefs = before
            controller.sampleKeepsToSettings = false
        }
        var shares: [(name: String, share: Double)] = []
        func measure(_ name: String) async {
            await settle(1.5)
            let (from, began) = (used(), Date())
            await settle(seconds)
            shares.append((name, (used() - from) / Date().timeIntervalSince(began) * 100))
        }
        controller.setDemo(false)
        store.prefs.showOverlay = false
        store.prefs.showTopBar = false
        await measure("nothing playing")
        controller.setDemo(true)
        await measure("a song, no window")
        app.showSettings()
        await settle(1)
        app.testingWindows.settings?.close()
        await settle(0.5)
        // Closing it ends the sample song.
        controller.setDemo(true)
        await measure("a song, Settings closed again")
        store.prefs.topBarOnlyWhenMenuBarHidden = false
        store.prefs.topBarWordMode = .highlight
        store.prefs.showTopBar = true
        await measure("top bar")
        store.prefs.topBarOnlyWhenMenuBarHidden = true
        await measure("top bar only over a hidden menu bar")
        store.prefs.show(.island, true)
        await measure("island")
        store.prefs.showTopBar = false
        store.prefs.showOverlay = true
        store.prefs.overlayWordByWord = true
        await measure("floating lyrics")
        store.prefs.showOverlay = false
        if app.fullScreen?.isShowing != true { app.toggleFullScreen() }
        await measure("full screen")
        if app.fullScreen?.isShowing == true { app.toggleFullScreen() }
        await settle(1)
        let text = shares.map { String(format: "%@ %.1f%%", $0.name, $0.share) }.joined(separator: ", ")
        guard let idle = shares.first, idle.share < 8 else { return .fail("busy with nothing to do: \(text)") }
        return .pass(text)
    }

    private func fullScreen() async -> Outcome {
        controller.setDemo(true)
        if app.fullScreen?.isShowing == true { app.toggleFullScreen(); await settle(1.0) }
        app.toggleFullScreen()
        await settle(1.5)
        let opened = app.fullScreen?.isShowing == true
        app.toggleFullScreen()
        await settle(1.5)
        let closed = app.fullScreen?.isShowing != true
        guard opened else { return .fail("did not open") }
        guard closed else { return .fail("did not close") }
        return .pass("opens and closes")
    }

    /// Draws the full-screen view with every combination of look, word effect and line effect,
    /// then every line count and font, in a break and out of one. Nothing here needs a display:
    /// a frame that cannot be drawn comes back empty.
    private func fullScreenOptions() async -> Outcome {
        let size = CGSize(width: 480, height: 270)
        var drawn = 0
        var failures: [String] = []
        func draw(_ scene: FullScreenScene, _ label: String) {
            let renderer = ImageRenderer(content: FullScreenStage(scene: scene, size: size))
            renderer.scale = 1
            if renderer.nsImage == nil { failures.append(label) } else { drawn += 1 }
        }
        for style in FullScreenStyle.allCases {
            for word in FullScreenWordEffect.allCases {
                for line in FullScreenLineEffect.allCases {
                    var scene = FullScreenScene.demo(style: style)
                    scene.wordEffect = word
                    scene.lineEffect = line
                    scene.showCover = true
                    scene.showTimes = true
                    scene.elapsed = 60
                    scene.duration = 200
                    draw(scene, "\(style.rawValue)/\(word.rawValue)/\(line.rawValue)")
                }
            }
        }
        for reach in FullScreenReach.allCases {
            for font in FontDesignChoice.allCases {
                for inBreak in [false, true] {
                    var scene = FullScreenScene.demo(style: .glow)
                    scene.reach = reach
                    scene.fontDesign = font.design
                    scene.textScale = 1.3
                    scene.dim = 0.4
                    if inBreak {
                        scene.fraction = 1
                        scene.breakElapsed = 3
                        scene.breakLength = 8
                        scene.center = 1.5
                    }
                    draw(scene, "\(reach.rawValue)/\(font.rawValue)/\(inBreak ? "break" : "no break")")
                }
            }
        }
        guard failures.isEmpty else { return .fail("could not draw: " + failures.prefix(6).joined(separator: ", ")) }
        return .pass("\(drawn) frames drawn")
    }

    private func settingsPages() async -> Outcome {
        app.showSettings()
        await settle(1.0)
        guard let window = app.testingWindows.settings, window.isVisible else { return .fail("Settings did not open") }
        for tab in SettingsTab.allCases {
            SettingsRouter.shared.tab = tab
            await settle(0.35)
            guard window.isVisible else { return .fail("Settings closed itself on the \(tab.rawValue) page") }
        }
        window.close()
        await settle(0.4)
        return .pass("\(SettingsTab.allCases.count) pages")
    }

    /// Goes to every setting the search knows, as clicking its result does, and checks its row was on the page.
    private func settingsSearch() async -> Outcome {
        app.showSettings()
        await settle(0.8)
        guard let window = app.testingWindows.settings, window.isVisible else { return .fail("Settings did not open") }
        let router = SettingsRouter.shared
        router.query = "bluetooth"
        await settle(0.4)
        guard SettingsIndex.search("bluetooth").first?.key == "Play the sound on" else { return .fail("“bluetooth” does not find the output") }
        guard SettingsIndex.search("equalzier").first?.key == "Equalizer" else { return .fail("a typing slip is not forgiven") }
        guard SettingsIndex.search("qqqqq").isEmpty else { return .fail("nonsense finds something") }
        var missing: [String] = []
        var instead = 0
        for item in SettingsIndex.items where !item.isPage {
            router.reveal(item)
            guard router.query.isEmpty, router.tab == item.tab, let aimed = router.target?.token else { return .fail("\(item.id) did not open its page") }
            await settle(0.3)
            if router.foundToken == aimed { continue }
            // Its row needs another setting switched on first: that one must show in its place.
            await settle(0.55)
            if item.fallback != nil, router.foundToken > aimed { instead += 1 } else { missing.append(item.id) }
        }
        window.close()
        await settle(0.4)
        guard missing.isEmpty else { return .fail("not on their pages: " + missing.prefix(12).joined(separator: "; ")) }
        return .pass("\(SettingsIndex.items.count) settings found on their pages, \(instead) of them through the switch that shows them")
    }

    private func otherWindows() async -> Outcome {
        controller.setDemo(true)
        await settle(0.4)
        app.showWelcome()
        app.showLyricSearch()
        await settle(1.0)
        let windows = app.testingWindows
        var missing: [String] = []
        if windows.welcome?.isVisible != true { missing.append("Welcome") }
        if windows.search?.isVisible != true { missing.append("Find lyrics") }
        for window in [windows.welcome, windows.search] { window?.close() }
        await settle(0.4)
        guard missing.isEmpty else { return .fail("did not open: \(missing.joined(separator: ", "))") }
        return .pass("both opened")
    }

    // MARK: Menu

    private func menuItems() async -> Outcome {
        guard let menu = app.testingMenu() else { return .fail("the menu could not be built") }
        var count = 0
        var problems: [String] = []
        func walk(_ menu: NSMenu) {
            for item in menu.items where !item.isSeparatorItem {
                count += 1
                if item.title.isEmpty && item.attributedTitle == nil { problems.append("an item with no title") }
                if let action = item.action, item.submenu == nil {
                    guard let target = item.target else { problems.append("\"\(item.title)\" has an action but no target"); continue }
                    if !target.responds(to: action) { problems.append("\"\(item.title)\" asks for \(action), which its target lacks") }
                }
                if let sub = item.submenu { walk(sub) }
            }
        }
        walk(menu)
        guard problems.isEmpty else { return .fail(problems.prefix(5).joined(separator: "; ")) }
        return .pass("\(count) items")
    }

    /// The card for one line draws: the right size, with the white of the words on a darker ground.
    private func lyricCard() async -> Outcome {
        guard let image = LyricCard.render(line: "Hello darkness, my old friend", title: "The Sound of Silence", artist: "Simon & Garfunkel", cover: Self.sampleCover(), seed: "selftest") else {
            return .fail("the card could not be drawn")
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return .fail("the card has no pixels") }
        let width = bitmap.pixelsWide, height = bitmap.pixelsHigh
        var bright = 0, total = 0
        for y in stride(from: 0, to: height, by: 4) {
            for x in stride(from: 0, to: width, by: 4) {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                total += 1
                if c.redComponent > 0.92, c.greenComponent > 0.92, c.blueComponent > 0.92 { bright += 1 }
            }
        }
        let share = total > 0 ? Double(bright) / Double(total) : 0
        guard width >= 1000, height >= 1000 else { return .fail("the card is \(width) x \(height)") }
        guard share > 0.01, share < 0.4 else { return .fail(String(format: "white words cover %.1f%% of the card", share * 100)) }
        LyricCard.copy(image, text: "Hello darkness, my old friend")
        let onBoard = NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil)
        return onBoard ? .pass(String(format: "%d x %d, words cover %.1f%%, on the clipboard", width, height, share * 100)) : .fail("the picture did not reach the clipboard")
    }

    private func menuBarPanel() async -> Outcome {
        var problems: [String] = []
        play("Night Ferry", "Lantern Hours", seconds: 200, at: 30)
        try? await Task.sleep(nanoseconds: 400_000_000)
        var sent: [String] = []
        app.monitor.transportForTesting = { sent.append($0) }
        defer { app.monitor.transportForTesting = nil }

        // The buttons: each reaches the music app, and play and pause show at once.
        if !controller.canControlPlayback || !controller.canSkip { problems.append("the buttons are off while a song plays") }
        controller.togglePlayPause()
        if app.monitor.snapshot?.isPlaying != false { problems.append("pause was not shown at once") }
        controller.togglePlayPause()
        if app.monitor.snapshot?.isPlaying != true { problems.append("play was not shown at once") }
        controller.skip(forward: true)
        controller.skip(forward: false)
        if sent != ["playpause", "playpause", "next track", "previous track"] { problems.append("the music app was sent \(sent)") }

        // The demo song is not a real one: nothing is sent for it.
        sent.removeAll()
        controller.setDemo(true)
        if controller.canControlPlayback { problems.append("the buttons are live on the demo song") }
        controller.togglePlayPause()
        controller.skip(forward: true)
        if !sent.isEmpty { problems.append("the demo song sent \(sent)") }
        controller.setDemo(false)
        play("Night Ferry", "Lantern Hours", seconds: 200, at: 30)
        try? await Task.sleep(nanoseconds: 300_000_000)

        // The panel draws: the play button is in the accent colour (gold here, which is easy to tell from the rest).
        let accentBefore = app.store.prefs.accent
        app.store.prefs.accent = AccentPalette.gold
        defer { app.store.prefs.accent = accentBefore }
        if let view = app.testingPanel() {
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(origin: .zero, size: PlayerPanelView.size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false   // an NSWindow made in code is otherwise freed a second time on close
            window.contentView = host
            window.orderFront(nil)
            defer { window.close() }
            try? await Task.sleep(nanoseconds: 600_000_000)
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                var accent = 0
                for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
                    for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.9 else { continue }
                        if c.redComponent > 0.7, c.greenComponent > 0.55, c.blueComponent < 0.65, c.redComponent - c.blueComponent > 0.2 { accent += 1 }
                    }
                }
                if accent < 150 { problems.append("the panel did not draw its play button (\(accent) accent pixels)") }
            } else {
                problems.append("the panel could not be drawn")
            }
        } else {
            problems.append("there is no panel")
        }

        // The icon: the panel's own action while it is on, the menu itself while it is off.
        let start = store.prefs.menuBarPanel
        store.prefs.menuBarPanel = false
        try? await Task.sleep(nanoseconds: 250_000_000)
        let off = app.testingClickStyle()
        store.prefs.menuBarPanel = true
        try? await Task.sleep(nanoseconds: 250_000_000)
        let on = app.testingClickStyle()
        store.prefs.menuBarPanel = start
        try? await Task.sleep(nanoseconds: 250_000_000)
        if off?.hasMenu != true || off?.hasAction != false { problems.append("panel off: the icon should open the menu itself") }
        if on?.hasMenu != false || on?.hasAction != true { problems.append("panel on: the icon should run its own action, with no menu attached") }

        return problems.isEmpty
            ? .pass("play, pause, next and back reach the music app, the panel draws, and the icon follows the setting")
            : .fail(problems.joined(separator: "; "))
    }

    // MARK: A real song, played through the app without a music app

    /// Picks a key for every song and says what two songs are in, as the pitch card does. No sound is touched.
    private func ownTimeAgainstHearing() async -> Outcome {
        let before = app.store.prefs
        defer {
            app.store.prefs = before
            controller.songTimings.forgetAll()
        }
        app.store.prefs.trackOffsets = [:]
        let lrc = (0..<12).map { String(format: "[%02d:%02d.00]made up line number %d", (10 + $0 * 10) / 60, (10 + $0 * 10) % 60, $0 + 1) }.joined(separator: "\n")
        play("Stray Click", "Lantern Hours", seconds: 260, at: 1, playing: false)
        await settle(0.5)
        guard controller.importLyrics(fileText: lrc), controller.lines.count == 12, let id = controller.snapshot?.trackID else { return .fail("the test lyrics did not load") }
        let usual = controller.effectiveOffset(for: id)
        func moved() -> Double { controller.effectiveOffset(for: id) - usual }
        app.store.prefs.trackOffsets[id] = 1
        controller.hearSingingForTesting(1.8)
        guard abs(moved() - 1) < 0.01 else { return .fail("a time set by hand that was about right was changed to \(moved())") }
        app.store.prefs.trackOffsets[id] = -32
        controller.hearSingingForTesting(31)
        guard abs(moved() - 31) < 0.01, app.store.prefs.trackOffsets[id] == nil else { return .fail("a time set by hand that was 63 s off stayed (\(moved()))") }
        controller.nudgeOffset(by: 5)
        controller.hearSingingForTesting(31)
        guard abs(moved() - 36) < 0.01 else { return .fail("a time set after listening was changed to \(moved())") }
        controller.resetTrackOffset()
        return .pass("-32 s gave way to +31 s; +1 s next to +1.8 s and a later change of +5 s stayed")
    }

    private func rememberedTiming() async -> Outcome {
        let before = app.store.prefs
        defer {
            app.store.prefs = before
            controller.songTimings.forgetAll()
        }
        app.store.prefs.listenToAlign = true
        app.store.prefs.trackOffsets = [:]
        let lrc = (0..<12).map { String(format: "[%02d:%02d.00]remembered line number %d", (10 + $0 * 10) / 60, (10 + $0 * 10) % 60, $0 + 1) }.joined(separator: "\n")
        play("Second Hearing", "Lantern Hours", seconds: 200, at: 1, playing: false)
        await settle(0.5)
        guard controller.importLyrics(fileText: lrc), controller.lines.count == 12, let id = controller.snapshot?.trackID else { return .fail("the test lyrics did not load") }
        let plain = controller.lines
        let usual = controller.effectiveOffset(for: id)
        // Two seconds late, one line wrong by itself, and a part cut out that held the seventh line.
        controller.songTimings.keep(SongTiming(
            fingerprint: SongTiming.fingerprint(of: plain), shift: 2, sureness: 0.99, part: .init(skipFrom: 6, resume: 7, later: -8), moves: [2: 0.7]), for: id)
        play("Something Else", "Lantern Hours", seconds: 180, at: 1, playing: false)
        await settle(0.5)
        play("Second Hearing", "Lantern Hours", seconds: 200, at: 1, playing: false)
        guard await waitForLyrics(8) else { return .fail("the song's lyrics did not come back") }
        await settle(0.3)
        guard abs(controller.effectiveOffset(for: id) - usual - 2) < 0.01 else { return .fail("the shift was not put back (\(controller.effectiveOffset(for: id) - usual))") }
        guard controller.lines.count == 11, abs(controller.lines[2].time - 30.7) < 0.01, abs(controller.lines[6].time - 72) < 0.01, controller.lines[6].text.hasSuffix("8") else {
            return .fail("the break or the single line was not put right: \(controller.lines.map(\.time))")
        }
        // The same with the words of a line heard: they are lit when they were sung, and the line sung again keeps their pace.
        guard WordModel.shared() != nil else { return .fail("the app has no model to hear words with") }
        controller.songTimings.keep(SongTiming(
            fingerprint: SongTiming.fingerprint(of: plain), shift: 2, sureness: 0.99, words: [4: [53.5, 54, 54.5, 55.25]]), for: id)
        play("Something Else", "Lantern Hours", seconds: 180, at: 1, playing: false)
        await settle(0.5)
        play("Second Hearing", "Lantern Hours", seconds: 200, at: 1, playing: false)
        guard await waitForLyrics(8) else { return .fail("the song's lyrics did not come back the second time") }
        await settle(0.3)
        guard controller.lines.count == 12, controller.lines[4].words.map(\.time) == [51.5, 52, 52.5, 53.25] else {
            return .fail("the words heard were not used: \(controller.lines.count > 4 ? controller.lines[4].words.map(\.time) : [])")
        }
        controller.forgetSongTiming()
        await settle(0.2)
        guard controller.lines.map(\.time) == plain.map(\.time), abs(controller.effectiveOffset(for: id) - usual) < 0.01, controller.songTimings.count == 0 else {
            return .fail("forgetting it did not put the lines back")
        }
        return .pass("shift, break, single line and heard words back at once; forgotten when asked")
    }

    private func soundSwitch() async -> Outcome {
        let before = app.store.prefs
        defer { app.store.prefs = before }
        app.store.prefs.audioEffects = AudioEffectSettings()
        app.toggleSound()
        guard !app.store.prefs.audioEffects.paused else { return .fail("it switched with no effect on") }
        app.store.prefs.audioEffects.bassOn = true
        app.store.prefs.audioEffects.bassAmount = 0.65
        guard menuTexts().contains(tr("Sound Effects")) else { return .fail("it is not in the menu") }
        app.toggleSound()
        await settle(0.2)
        let off = app.store.prefs.audioEffects
        guard off.paused, off.bassOn, !off.isHeard, !off.asHeard.isOn else { return .fail("off did not rest the effects, or lost them") }
        app.toggleSound()
        await settle(0.2)
        let on = app.store.prefs.audioEffects
        guard on.isHeard, on.asHeard.bassOn, on.bassAmount == 0.65 else { return .fail("on did not bring the effects back as they were") }
        return .pass("off and on with the bass still at 65%")
    }

    private func soundProfiles() async -> Outcome {
        let store = app.store, before = store.prefs
        defer { store.prefs = before }
        store.prefs.soundProfiles = SoundProfiles()
        store.pick(.cinema)
        store.prefs.audioEffects.bassAmount = 0.45
        store.prefs.soundProfiles.save(store.prefs.audioEffects, as: "Movie night")
        let movies = store.prefs.audioEffects
        store.switchSoundOff()
        store.prefs.audioEffects.bassOn = true
        store.prefs.audioEffects.bassAmount = 1
        store.prefs.soundProfiles.save(store.prefs.audioEffects, as: "Loud")
        guard store.prefs.soundName == "Loud" else { return .fail("the sound just saved is not the one in use") }
        func entry(_ title: String, in menu: NSMenu?) -> NSMenuItem? {
            for item in menu?.items ?? [] {
                if item.title == title, item.action != nil { return item }
                if let found = entry(title, in: item.submenu) { return found }
            }
            return nil
        }
        guard let item = entry("Movie night", in: app.testingMenu()), item.state == .off, let action = item.action else { return .fail("it is not in the menu") }
        _ = item.target?.perform(action, with: item)
        await settle(0.2)
        guard store.prefs.audioEffects == movies, store.prefs.soundName == "Movie night" else { return .fail("the menu did not bring it back as it was") }
        guard entry("Movie night", in: app.testingMenu())?.state == .on, entry("Loud", in: app.testingMenu())?.state == .off else { return .fail("the menu marks the wrong one") }
        store.prefs.audioEffects.wideOn = true
        guard store.prefs.soundProfiles.isChanged(store.prefs.audioEffects) else { return .fail("a change to it was not noticed") }
        store.pick(.night)
        guard store.prefs.soundProfileInUse == nil, store.prefs.soundProfiles.all.count == 2,
              let saved = try? JSONEncoder().encode(store.prefs), let back = try? JSONDecoder().decode(Preferences.self, from: saved),
              back.soundProfiles == store.prefs.soundProfiles else { return .fail("they were not kept with the settings") }
        return .pass("two saved, one brought back from the menu, both kept")
    }

    private func songKeys() async -> Outcome {
        let effects = SoundEffects.shared
        let before = app.store.prefs
        defer { app.store.prefs = before }
        app.store.prefs.audioEffects.pitchOn = true
        app.store.prefs.audioEffects.pitchToKey = true
        app.store.prefs.audioEffects.pitchKey = 2   // D major
        play("Night Ferry", "Lantern Hours", seconds: 200, at: 30)
        await settle(0.4)
        guard effects.songKey == nil, effects.semitones == 0 else { return .fail("a song whose key is not known was moved") }
        effects.setSongKey(SongKey(tonic: 4, minor: false, byHand: true))   // E major
        guard effects.semitones == -2 else { return .fail("E major to D major moved by \(effects.semitones), not -2") }
        guard effects.harmonyScale == 2 else { return .fail("a harmony would sing in \(effects.harmonyScale.map(String.init) ?? "no key"), not in D major") }
        play("Paper Harbour", "Lantern Hours", seconds: 180, at: 10)
        await settle(0.4)
        guard effects.songKey == nil, effects.semitones == 0 else { return .fail("the next song kept the last one's key") }
        effects.setSongKey(SongKey(tonic: 9, minor: true, byHand: true))   // A minor, the notes of C major
        guard effects.semitones == 2 else { return .fail("A minor to D major's notes moved by \(effects.semitones), not 2") }
        play("Night Ferry", "Lantern Hours", seconds: 200, at: 0)
        await settle(0.4)
        guard effects.semitones == -2 else { return .fail("the first song's key was not remembered") }
        effects.setSongKey(nil)
        guard effects.songKey == nil, app.store.prefs.songKeys.count == before.songKeys.count + 1 else { return .fail("a key set by hand could not be taken back") }
        return .pass("E major down 2, A minor up 2, remembered when the song comes back")
    }

    /// Hands the app a song as if Spotify were playing it. Polling is switched off, because a poll
    /// finding no music app would clear it.
    private func play(_ title: String, _ artist: String, seconds: Double, at position: Double, playing: Bool = true) {
        controller.setDemo(false)
        app.monitor.pollingPausedForTesting = true
        app.monitor.setSnapshotForTesting(PlaybackSnapshot(
            trackID: "spotify:track:selftest\(title.filter { $0.isLetter || $0.isNumber })", title: title, artist: artist, album: "", duration: seconds,
            artworkURL: nil, isPlaying: playing, position: position, sampledAt: ProcessInfo.processInfo.systemUptime
        ))
    }

    private func playBlindingLights(at position: Double, playing: Bool = true) {
        play("Blinding Lights", "The Weeknd", seconds: 200, at: position, playing: playing)
    }

    private func waitForLyrics(_ seconds: Double) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if controller.hasLyrics { return true }
            await settle(0.25)
        }
        return controller.hasLyrics
    }

    /// Every line of text in the status menu, including its submenus.
    private func menuTexts() -> [String] {
        var out: [String] = []
        func walk(_ menu: NSMenu) {
            for item in menu.items where !item.isSeparatorItem {
                out.append(item.attributedTitle?.string ?? item.title)
                if let sub = item.submenu { walk(sub) }
            }
        }
        if let menu = app.testingMenu() { walk(menu) }
        return out
    }

    /// What the app itself recorded about the lookup and recent events, for a failure message.
    private func lookupSummary() -> String {
        let lines = controller.diagnosticLines()
        var out: [String] = []
        if let start = lines.firstIndex(of: "Lyrics lookup for this song:") {
            out += lines[start...].prefix(12)
        }
        out += lines.suffix(8)
        return out.joined(separator: " // ")
    }

    private func lockLyricsInTheMiddle() async -> Outcome {
        guard let screen = NSScreen.screens.first else { return .skip("no screen on this machine") }
        let was = (store.prefs.lockScreenMiddle, store.prefs.lockScreenMiddleHeight, store.prefs.lockScreenMiddleX)
        let look = (
            store.prefs.lockScreenWidth, store.prefs.lockScreenBlockHeight, store.prefs.lockScreenCoverPlace, store.prefs.lockScreenPrevious,
            store.prefs.lockScreenWordMode, store.prefs.lockScreenAlign, store.prefs.lockScreenColor
        )
        let coverWas = store.prefs.lockScreenCover
        let coverSizeWas = store.prefs.lockScreenCoverSize
        defer {
            store.prefs.lockScreenCoverSize = coverSizeWas
            store.prefs.lockScreenCover = coverWas
            controller.setArtworkForTesting(nil)
            store.prefs.lockScreenMiddle = was.0
            store.prefs.lockScreenMiddleHeight = was.1
            store.prefs.lockScreenMiddleX = was.2
            store.prefs.lockScreenWidth = look.0
            store.prefs.lockScreenBlockHeight = look.1
            store.prefs.lockScreenCoverPlace = look.2
            store.prefs.lockScreenPrevious = look.3
            store.prefs.lockScreenWordMode = look.4
            store.prefs.lockScreenAlign = look.5
            store.prefs.lockScreenColor = look.6
            _ = app.simulateLockForTesting(false)
        }
        play("Lock Lyrics Song", "Nobody", seconds: 120, at: 20)
        await settle(0.6)
        // Let the lookup for this made-up song finish, so it cannot replace the lyrics set below.
        let wait = Date().addingTimeInterval(30)
        while Date() < wait, controller.status == .idle || controller.status == .loading { await settle(0.25) }
        let lrc = (0..<12).map { index -> String in
            let seconds = 5 + index * 10
            return String(format: "[%02d:%02d.00]Line number %d", seconds / 60, seconds % 60, index)
        }.joined(separator: "\n")
        guard controller.importLyrics(fileText: lrc), controller.hasLyrics else { return .fail("the test lyrics did not load (\(controller.statusText))") }

        func state() -> (shown: Bool, level: Int, frame: NSRect) {
            guard let w = app.lockLyrics?.window else { return (false, 0, .zero) }
            return (true, w.level.rawValue, w.frame)
        }
        let shield = Int(CGShieldingWindowLevel())
        var problems: [String] = []
        if !LockScreenSpace.shared.prepare() { problems.append("the layer above the lock screen could not be made: \(LockScreenSpace.shared.status)") }
        store.prefs.lockScreenMiddle = true
        store.prefs.lockScreenMiddleHeight = 0.5
        store.prefs.lockScreenMiddleX = 0.5
        await settle(0.3)
        if state().shown { problems.append("showing before the Mac was locked") }
        _ = app.simulateLockForTesting(true)
        await settle(0.5)
        let locked = state()
        guard locked.shown else { return .fail("locked with music playing, but nothing shows in the middle. \(app.lockLyrics?.report() ?? "no controller")") }
        if locked.level <= shield { problems.append("not above the lock screen (level \(locked.level))") }
        if app.lockLyrics?.report().contains("ready") != true { problems.append("the report does not show the layer above the lock screen as ready: \(app.lockLyrics?.report() ?? "")") }
        if abs(locked.frame.midX - screen.frame.midX) > 1.5 { problems.append("not centred across the screen") }
        let expected = screen.frame.maxY - screen.frame.height * 0.5
        if abs(locked.frame.midY - expected) > 1.5 { problems.append("not at the chosen height (middle at \(locked.frame.midY), expected \(expected))") }

        store.prefs.lockScreenMiddleHeight = 0.38
        await settle(0.4)
        let moved = state()
        if abs(moved.frame.midY - (screen.frame.maxY - screen.frame.height * 0.38)) > 1.5 { problems.append("did not move when the height was changed") }
        store.prefs.lockScreenMiddleX = 0.6
        await settle(0.4)
        let across = state()
        let wanted = LockLyricsLayout.frame(on: screen, x: 0.6, y: 0.38)
        if abs(across.frame.midX - wanted.midX) > 1.5 { problems.append("did not move across when the position was changed (middle at \(across.frame.midX), expected \(wanted.midX))") }

        // The size is the person's to choose, and every layout draws without leaving the screen.
        store.prefs.lockScreenWidth = 0.4
        store.prefs.lockScreenBlockHeight = 300
        await settle(0.4)
        let sized = state()
        if abs(sized.frame.width - screen.frame.width * 0.4) > 2 { problems.append("the width did not follow the setting (\(sized.frame.width) wide on a \(screen.frame.width) screen)") }
        if abs(sized.frame.height - 300) > 2 { problems.append("the height did not follow the setting (\(sized.frame.height))") }
        // With a cover, every place for it and every alignment of the text must really draw: the words
        // and the cover, in the window itself and not only in a preview.
        store.prefs.lockScreenCover = true
        controller.setArtworkForTesting(Self.sampleCover())
        for place in LockCoverPlace.allCases {
            for align in TextAlignChoice.allCases {
                store.prefs.lockScreenCoverPlace = place
                store.prefs.lockScreenAlign = align
                store.prefs.lockScreenPrevious = true
                store.prefs.lockScreenWordMode = .highlight
                store.prefs.lockScreenColor = RGBAColor(hex: 0xFFD166)
                await settle(0.3)
                if !state().shown { problems.append("the lyrics went away with the cover \(place.rawValue) and the text \(align.rawValue)"); continue }
                guard let ink = Self.inkShares(of: app.lockLyrics?.window) else { problems.append("the window could not be drawn to check it (cover \(place.rawValue), text \(align.rawValue))"); continue }
                let summary = String(format: "ink %.1f%% left %.1f%% middle %.1f%% right %.1f%%", ink.all * 100, ink.left * 100, ink.middle * 100, ink.right * 100)
                if ink.all < 0.004 { problems.append("nothing is drawn with the cover \(place.rawValue) and the text \(align.rawValue) (\(summary))"); continue }
                if place == .left, ink.left < 0.03 { problems.append("the cover is not drawn on the left (\(summary), text \(align.rawValue))") }
                if place == .right, ink.right < 0.03 { problems.append("the cover is not drawn on the right (\(summary), text \(align.rawValue))") }
            }
        }
        // A narrow space with a big cover leaves the lines little room: they must still be drawn.
        store.prefs.lockScreenWidth = 0.25
        store.prefs.lockScreenCoverSize = 220
        for place in [LockCoverPlace.left, .right] {
            store.prefs.lockScreenCoverPlace = place
            await settle(0.3)
            if let ink = Self.inkShares(of: app.lockLyrics?.window) {
                let summary = String(format: "ink %.1f%% left %.1f%% middle %.1f%% right %.1f%%", ink.all * 100, ink.left * 100, ink.middle * 100, ink.right * 100)
                // The cover alone is solid orange; the words must add to it.
                if ink.all < 0.2 { problems.append("a narrow space with a big cover on the \(place.rawValue) draws too little (\(summary))") }
            } else { problems.append("the narrow window could not be drawn to check it") }
        }
        store.prefs.lockScreenCoverSize = coverSizeWas
        store.prefs.lockScreenWidth = look.0
        store.prefs.lockScreenBlockHeight = look.1

        // Paused music: nothing to show.
        play("Lock Lyrics Song", "Nobody", seconds: 120, at: 20, playing: false)
        await settle(0.6)
        if state().shown { problems.append("still showing with the music paused") }
        play("Lock Lyrics Song", "Nobody", seconds: 120, at: 20, playing: true)
        await settle(0.6)
        if !state().shown { problems.append("did not come back when the music played again") }

        _ = app.simulateLockForTesting(false)
        await settle(0.4)
        if state().shown { problems.append("still showing after the unlock") }
        store.prefs.lockScreenMiddle = false
        await settle(0.3)
        _ = app.simulateLockForTesting(true)
        await settle(0.4)
        if state().shown { problems.append("showing with the option off") }
        guard problems.isEmpty else { return .fail(problems.joined(separator: "; ") + ". " + (app.lockLyrics?.report() ?? "")) }
        return .pass("locked: shown above the lock screen (level \(locked.level)) at the chosen height, followed the chosen size and every cover place and alignment, hidden when paused, unlocked or off")
    }

    /// A plain orange square, for a cover.
    static func sampleCover() -> NSImage {
        NSImage(size: NSSize(width: 240, height: 240), flipped: false) { rect in
            NSColor.orange.setFill()
            rect.fill()
            return true
        }
    }

    /// How much of a window's content is drawn (not see-through): all of it and its left, middle and right thirds.
    static func inkShares(of window: NSWindow?) -> (all: Double, left: Double, middle: Double, right: Double)? {
        guard let view = window?.contentView else { return nil }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let width = rep.pixelsWide, height = rep.pixelsHigh
        guard width >= 3, height >= 1 else { return nil }
        var lit = [0, 0, 0], seen = [0, 0, 0]
        for y in stride(from: 0, to: height, by: 3) {
            for x in stride(from: 0, to: width, by: 3) {
                let third = min(2, x * 3 / width)
                seen[third] += 1
                if let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.05 { lit[third] += 1 }
            }
        }
        func share(_ i: Int) -> Double { seen[i] > 0 ? Double(lit[i]) / Double(seen[i]) : 0 }
        let total = Double(seen.reduce(0, +))
        return (total > 0 ? Double(lit.reduce(0, +)) / total : 0, share(0), share(1), share(2))
    }

    private func lockLyricsPlaced() async -> Outcome {
        guard let screen = NSScreen.screens.first, let editor = app.lockPositionEditor else { return .skip("no screen on this machine") }
        let was = (store.prefs.lockScreenMiddleX, store.prefs.lockScreenMiddleHeight)
        defer {
            store.prefs.lockScreenMiddleX = was.0
            store.prefs.lockScreenMiddleHeight = was.1
            editor.close()
        }
        store.prefs.lockScreenMiddleX = 0.5
        store.prefs.lockScreenMiddleHeight = 0.46
        var problems: [String] = []
        editor.begin()
        await settle(0.3)
        guard editor.isEditing, let preview = editor.window else { return .fail("the preview did not open") }
        let start = LockLyricsLayout.frame(on: screen, x: 0.5, y: 0.46)
        if abs(preview.frame.midX - start.midX) > 1.5 || abs(preview.frame.midY - start.midY) > 1.5 { problems.append("the preview did not open where the lyrics are now") }
        if preview.ignoresMouseEvents { problems.append("the preview cannot be dragged: it ignores the mouse") }
        if !preview.isMovableByWindowBackground { problems.append("the preview is not movable by its background") }

        // Dragging it somewhere else, then pressing Done.
        let goal = LockLyricsLayout.frame(on: screen, x: 0.62, y: 0.3)
        preview.setFrame(goal, display: true)
        editor.finish()
        await settle(0.2)
        if editor.isEditing { problems.append("the preview stayed up after Done") }
        if abs(store.prefs.lockScreenMiddleX - 0.62) > 0.01 { problems.append("the place across was not kept (\(store.prefs.lockScreenMiddleX))") }
        if abs(store.prefs.lockScreenMiddleHeight - 0.3) > 0.01 { problems.append("the height was not kept (\(store.prefs.lockScreenMiddleHeight))") }

        // A drag that leaves the edge of the screen still gives a place on it.
        let off = NSRect(x: screen.frame.maxX - 40, y: screen.frame.maxY - 40, width: goal.width, height: goal.height)
        let place = LockLyricsLayout.fractions(of: off, on: screen)
        let back = LockLyricsLayout.frame(on: screen, x: place.x, y: place.y)
        if !screen.frame.insetBy(dx: -1, dy: -1).contains(back) { problems.append("a drag off the edge was kept off the screen") }
        guard problems.isEmpty else { return .fail(problems.joined(separator: "; ")) }
        return .pass("the preview opens where the lyrics are, keeps the place it was dragged to, and cannot leave the screen")
    }

    private func lockScreenNeverSwitches() async -> Outcome {
        let was = (store.prefs.fullScreenOnLockScreen, store.prefs.lockScreenMiddle)
        defer {
            store.prefs.fullScreenOnLockScreen = was.0
            store.prefs.lockScreenMiddle = was.1
            app.simulateLockForTesting(false)
            app.fullScreen?.hide()
        }
        playBlindingLights(at: 40)
        await settle(0.6)
        guard controller.snapshot?.isPlaying == true else { return .fail("no song was playing for the test") }
        var problems: [String] = []
        store.prefs.fullScreenOnLockScreen = true
        store.prefs.lockScreenMiddle = true
        await settle(0.3)
        app.simulateLockForTesting(true)
        if app.lockIdleCheckForTesting(idle: 30) { problems.append("switched to the full-screen view with lyrics in the middle on") }
        app.fullScreen?.hide()
        // Without the middle lyrics, the full-screen takeover still works, so the test above means something.
        store.prefs.lockScreenMiddle = false
        await settle(0.3)
        if !app.lockIdleCheckForTesting(idle: 30) { problems.append("the full-screen view did not open on a quiet lock screen when it was the choice") }
        app.simulateLockForTesting(false)
        await settle(0.3)
        if app.fullScreen?.isShowing == true { problems.append("the full-screen view stayed open after the unlock") }
        guard problems.isEmpty else { return .fail(problems.joined(separator: "; ")) }
        return .pass("with both options set, the middle lyrics win and nothing switches; with only full screen it opens, and it closes on unlock")
    }

    private func masterSwitch() async -> Outcome {
        defer { store.prefs.appEnabled = true }
        playBlindingLights(at: 40)
        await settle(0.6)
        guard controller.snapshot != nil else { return .fail("no song shown before the switch was turned off") }
        store.prefs.appEnabled = false
        await settle(0.6)
        var problems: [String] = []
        if controller.snapshot != nil { problems.append("a song is still held with the switch off") }
        if controller.shouldShowOverlay(prefs: store.prefs) { problems.append("the floating window would still show") }
        if !app.monitor.suspended { problems.append("the music app is still being asked") }
        // A song that starts while it is off is not picked up either.
        playBlindingLights(at: 50)
        await settle(0.6)
        if controller.snapshot != nil { problems.append("a song that started while off was picked up") }
        let offMenu = menuTexts()
        if !offMenu.contains(tr("LyricBar On")) { problems.append("the menu has no way to turn it back on") }
        if offMenu.contains(tr("Floating Lyrics")) { problems.append("the menu still lists the lyric windows while off") }
        store.prefs.appEnabled = true
        await settle(0.6)
        if controller.snapshot == nil { problems.append("the song did not come back when switched on") }
        if app.monitor.suspended { problems.append("the music app is still not being asked after switching on") }
        guard problems.isEmpty else { return .fail(problems.joined(separator: "; ")) }
        return .pass("off: nothing held, shown or read, menu offers On; on: the song is back")
    }

    private func realSongTiming() async -> Outcome {
        playBlindingLights(at: 24)
        guard await waitForLyrics(25) else { return .fail("no lyrics after 25 s (\(controller.statusText)). \(lookupSummary())") }
        playBlindingLights(at: 40)      // same song, so no new lookup: just a known place to count from
        await settle(0.5)
        return await lineTiming(label: "Blinding Lights")
    }

    private func floatingWindowReal() async -> Outcome {
        playBlindingLights(at: 60)
        store.prefs.showOverlay = true
        await settle(1.0)
        guard app.overlay?.window.isVisible == true else { return .fail("not on screen with the switch on and lyrics playing") }
        store.prefs.showOverlay = false
        await settle(0.9)
        let hidden = app.overlay?.window.isVisible != true
        store.prefs.showOverlay = true
        await settle(0.9)
        guard hidden else { return .fail("still on screen with the switch off") }
        guard app.overlay?.window.isVisible == true else { return .fail("did not come back when switched on again") }
        return .pass("shows, hides and comes back")
    }

    private func waitingTopBar() async -> Outcome {
        let before = store.prefs
        defer { store.prefs = before }
        playBlindingLights(at: 60)
        store.prefs.showOverlay = false
        store.prefs.show(.strip, true)
        store.prefs.topBarOnlyWhenMenuBarHidden = true
        await settle(1.5)
        guard app.testingWindows.topBar?.isVisible != true else { return .skip("the menu bar is hidden here, so it shows") }
        let texts = menuTexts(), offer = tr("Always show it")
        guard texts.contains(tr("The top bar only appears in full-screen apps (Settings → Top bar)")) else { return .fail("the menu does not say why nothing is on screen") }
        guard texts.contains(offer) else { return .fail("the menu does not offer to show it") }
        store.prefs.topBarOnlyWhenMenuBarHidden = false
        await settle(1.5)
        guard app.testingWindows.topBar?.isVisible == true else { return .fail("still not on screen when set to Always") }
        guard !menuTexts().contains(offer) else { return .fail("the menu still offers to show it") }
        return .pass("the menu says why and offers to show it, and then it is on screen")
    }

    private func pausedHides() async -> Outcome {
        store.prefs.hideWhenPaused = true
        playBlindingLights(at: 70, playing: false)
        await settle(1.0)
        let hidden = app.overlay?.window.isVisible != true
        let reason = controller.hiddenReason(prefs: store.prefs)
        let expected = tr("Hidden while paused (Settings → General)")
        let inMenu = menuTexts().contains(expected)
        store.prefs.hideWhenPaused = false
        playBlindingLights(at: 70)
        await settle(1.0)
        let back = app.overlay?.window.isVisible == true
        guard hidden else { return .fail("the window stayed up while paused") }
        guard reason == expected else { return .fail("hiddenReason said \(reason ?? "nothing")") }
        guard inMenu else { return .fail("the menu did not say why it is hidden") }
        guard back else { return .fail("the window did not come back after resuming") }
        return .pass("hides while paused, the menu explains, and it comes back")
    }

    private func syncEditorReal() async -> Outcome {
        playBlindingLights(at: 80)
        await settle(0.5)
        app.showSyncEditor()
        await settle(1.0)
        let visible = app.testingWindows.sync?.isVisible == true
        app.testingWindows.sync?.close()
        await settle(0.3)
        return visible ? .pass("opened") : .fail("did not open for a song with lyrics")
    }

    private func offsets() async -> Outcome {
        playBlindingLights(at: 90)
        await settle(0.4)
        controller.resetTrackOffset()
        controller.nudgeOffset(by: 0.5)
        guard abs(controller.currentTrackOffset - 0.5) < 0.01 else { return .fail("nudge gave \(controller.currentTrackOffset)") }
        if let url = URL(string: "lyricbar://offset?by=0.5") { app.application(NSApp, open: [url]) }
        await settle(0.3)
        guard abs(controller.currentTrackOffset - 1.0) < 0.01 else { return .fail("the link gave \(controller.currentTrackOffset)") }
        controller.nudgeOffset(by: -1.0)
        guard controller.currentTrackOffset == 0 else { return .fail("back to zero gave \(controller.currentTrackOffset)") }
        return .pass("+0.5, +0.5 by link, then back to 0")
    }

    private func noLyricsSong() async -> Outcome {
        store.prefs.hideWhenNoLyrics = true
        play("Zzyzx Qwertyuiop Nonexistent", "Nobody Qqqq 12345", seconds: 180, at: 10)
        let waitEnd = Date().addingTimeInterval(45)
        while Date() < waitEnd, controller.status == .loading || controller.status == .idle { await settle(0.25) }
        guard !controller.hasLyrics else { return .fail("found lyrics for a song that does not exist") }
        let shownDuringNotice = app.overlay?.window.isVisible == true
        let hideEnd = Date().addingTimeInterval(12)
        while Date() < hideEnd, app.overlay?.window.isVisible == true { await settle(0.25) }
        let hidden = app.overlay?.window.isVisible != true
        let reason = controller.hiddenReason(prefs: store.prefs)
        let expected = tr("The lyrics window stays hidden for songs without lyrics (Settings → General)")
        let inMenu = menuTexts().contains(expected)
        guard hidden else { return .fail("the window was still up 12 s after the lookup ended") }
        guard reason == expected else { return .fail("hiddenReason said \(reason ?? "nothing")") }
        guard inMenu else { return .fail("the menu did not say why it is hidden") }
        return .pass("status \"\(controller.statusText)\", notice \(shownDuringNotice ? "shown" : "not shown"), then hidden, and the menu explains")
    }

    // MARK: Links

    private func urlLinks() async -> Outcome {
        controller.setDemo(true)
        func follow(_ link: String) {
            if let url = URL(string: link) { app.application(NSApp, open: [url]) }
        }
        var failures: [String] = []
        func expect(_ ok: Bool, _ what: String) { if !ok { failures.append(what) } }

        follow("lyricbar://lyrics/off"); await settle(0.3); expect(!store.prefs.showOverlay, "lyrics/off")
        follow("lyricbar://lyrics/on"); await settle(0.3); expect(store.prefs.showOverlay, "lyrics/on")
        follow("lyricbar://lyrics"); await settle(0.3); expect(!store.prefs.showOverlay, "lyrics toggles")
        follow("lyricbar://lyrics/on"); await settle(0.3)
        follow("lyricbar://topbar/on"); await settle(0.3); expect(store.prefs.showTopBar, "topbar/on")
        follow("lyricbar://topbar/off"); await settle(0.3); expect(!store.prefs.showTopBar, "topbar/off")
        follow("lyricbar://fullscreen/on"); await settle(1.5); expect(app.fullScreen?.isShowing == true, "fullscreen/on")
        follow("lyricbar://fullscreen/off"); await settle(1.5); expect(app.fullScreen?.isShowing != true, "fullscreen/off")
        follow("lyricbar://settings"); await settle(1.0); expect(app.testingWindows.settings?.isVisible == true, "settings")
        app.testingWindows.settings?.close()
        // Nonsense must change nothing and not crash.
        let before = store.prefs.showOverlay
        follow("lyricbar://nonsense"); follow("lyricbar://offset?by=99"); follow("lyricbar://lyrics/maybe"); follow("lyricbar://reload")
        await settle(0.5)
        expect(store.prefs.showOverlay == before, "unknown links change nothing")
        guard failures.isEmpty else { return .fail("did not work: \(failures.joined(separator: ", "))") }
        return .pass("lyrics, topbar, fullscreen, settings, reload and bad links")
    }

    // MARK: Settings

    private func flipEverySwitch() async -> Outcome {
        controller.setDemo(true)
        store.prefs.showOverlay = true
        let original = store.prefs
        guard let data = try? JSONEncoder().encode(original),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .fail("settings could not be encoded") }
        // Tied to the machine or to macOS itself rather than to what LyricBar draws.
        let skip = ["login", "dock", "launch", "update", "youtube", "appenabled"]   // youtube reads the browsers on this Mac; the master switch has its own check
        var flipped = 0
        var problems: [String] = []
        for (key, value) in object {
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { continue }
            if skip.contains(where: { key.lowercased().contains($0) }) { continue }
            var changed = object
            changed[key] = !number.boolValue
            guard let bytes = try? JSONSerialization.data(withJSONObject: changed),
                  let prefs = try? JSONDecoder().decode(Preferences.self, from: bytes) else {
                problems.append("\(key): could not be read back")
                continue
            }
            store.prefs = prefs
            await settle(0.12)
            flipped += 1
            store.prefs = original
            await settle(0.05)
        }
        store.prefs = original
        guard problems.isEmpty else { return .fail(problems.joined(separator: "; ")) }
        return .pass("\(flipped) switches flipped and restored")
    }

    private func backupRoundTrip() async -> Outcome {
        var prefs = store.prefs
        prefs.globalOffset = 0.4
        prefs.trackOffsets["selftest:track"] = -1.5
        guard let data = try? JSONEncoder().encode(prefs),
              let wrapped = SettingsBackup.wrap(preferencesJSON: data, appVersion: "self-test"),
              let inner = SettingsBackup.unwrap(wrapped),
              let decoded = try? JSONDecoder().decode(Preferences.self, from: inner),
              let again = try? JSONEncoder().encode(decoded),
              let a = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
              let b = try? JSONSerialization.jsonObject(with: again) as? NSDictionary else { return .fail("the file could not be written or read back") }
        guard a.isEqual(b) else { return .fail("settings changed on the way through the file") }
        guard decoded.trackOffsets["selftest:track"] == -1.5 else { return .fail("a per-song timing was lost") }
        return .pass("\(inner.count) bytes, identical after reading back")
    }

    private func languages() async -> Outcome {
        let keys = ["Follow whichever app is playing", "Hidden while paused (Settings → General)", "Floating Lyrics", "Word by word"]
        var problems: [String] = []
        for language in UILanguage.allCases {
            store.prefs.language = language
            await settle(0.2)
            for key in keys {
                let text = tr(key)
                if text.isEmpty { problems.append("\(language.rawValue): empty for \"\(key)\"") }
                if language != .english && language != .system && text == key { problems.append("\(language.rawValue): \"\(key)\" is not translated") }
            }
        }
        store.prefs.language = .english
        guard problems.isEmpty else { return .fail(problems.prefix(6).joined(separator: "; ")) }
        return .pass("\(UILanguage.allCases.count) languages")
    }
}
