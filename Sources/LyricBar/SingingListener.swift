// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation
import IOKit.ps
import LyricBarCore

/// Follows the singing in a song while it plays and says where its lyrics belong (`SingingFinder`, which is tested).
/// Needs no speech recognition and no language: only the sound, which is used on this Mac and thrown away.
@available(macOS 14.2, *)
@MainActor
final class SingingListener {
    static let shared = SingingListener()

    /// Where the sound waits between arriving on the audio thread and being looked at.
    private final class Basket: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []

        func add(_ more: [Float]) {
            lock.lock(); defer { lock.unlock() }
            samples += more
        }

        func take() -> [Float] {
            lock.lock(); defer { lock.unlock() }
            let out = samples
            samples = []
            return out
        }
    }

    /// Does the counting away from the main thread, so nothing on the screen waits for it.
    private actor Worker {
        private var finder: SingingFinder
        private var ear: WordEar?
        private let sounds: [[[Int]]]
        private let pace: [[Double]]
        private let lateness: [Double]
        /// Where the lyrics seemed to belong the last time that was asked.
        private var lastLook: WordEar.Shift?
        private var lastSoon: WordEar.Shift?

        /// `texts` nil: the words need not be heard (again).
        init(sampleRate: Double, texts: [String]?, pace: [[Double]], before: WordEar.Heard?) {
            finder = SingingFinder(sampleRate: sampleRate)
            let net = texts == nil ? nil : WordModel.shared()
            let lateness = WordSounds.lateness(of: texts ?? [])
            // The large network is five times the work of the small ones. In Chinese, Japanese and Korean it puts two to five words
            // in a hundred right that they do not, in other languages about one: not worth the battery there.
            let speech = lateness.contains { $0 > 0 } || WordModel.isOnMains ? WordModel.speech() : nil
            ear = net.map { WordEar(net: $0, sampleRate: sampleRate, speech: speech, lyrics: texts ?? [], before: before) }
            sounds = net == nil ? [] : WordSounds.sounds(of: texts ?? [], lexicon: WordModel.lexicon)
            self.lateness = lateness
            // The pace is a guess from the letters, which says little about Chinese, Japanese and Korean: it only did harm there.
            self.pace = pace.enumerated().map { lateness.indices.contains($0.offset) && lateness[$0.offset] > 0 ? [] : $0.element }
        }

        func begin(at position: Double) {
            finder.begin(at: position)
            ear?.begin(at: position)
            lastLook = nil
            lastSoon = nil
        }
        /// How much of the song was heard, and whether there is more to say about its words.
        func add(_ samples: [Float]) -> (seconds: Double, moreWords: Bool) {
            finder.add(samples)
            return (finder.heardSeconds, ear?.add(samples) ?? false)
        }
        func peek() { ear?.peek() }
        /// The words are known: only the pattern of the singing is followed from here on.
        func stopWords() { ear = nil }
        /// The song is over, or another one plays: what is left is looked at too.
        func finishWords() { ear?.finish() }
        /// Where the lines are with nothing known about when they come.
        func wholeSong(duration: Double) -> WordEar.Whole? {
            ear?.placeFreely(sounds, duration: duration).map { WordEar.Whole(lines: WordEar.punctual($0.lines, lateness), absent: $0.absent) }
        }
        /// The lines whose words were heard. `times` says when each should come; nil for one that is not sung.
        func words(times: [Double?]) -> [Int: WordEar.Line] {
            guard let ear, times.count == sounds.count else { return [:] }
            let sung = times.indices.filter { times[$0] != nil }
            let when = sung.map { times[$0] ?? 0 }
            let found = ear.believed(sung.map { sounds[$0] }, times: when, pace: sung.map { pace.indices.contains($0) ? pace[$0] : [] }, lines: sung)
            return WordEar.punctual(Dictionary(uniqueKeysWithValues: found.map { (sung[$0.key], $0.value) }), lateness)
        }
        /// Where the lines are sung, once the words say so clearly.
        func shift(times: [Double], range: ClosedRange<Double>, shown: Double? = nil) -> WordEar.Shift? {
            guard let ear, times.count == sounds.count, ear.heardSeconds >= 7 else { return nil }
            let late = lateness.reduce(0, +) / Double(max(1, lateness.count))
            if let shown, ear.heardSeconds < 45 {
                // Against every place up to a minute away, also where the lyrics could not be that far off: one that only beats its neighbours says little.
                let wide = min(range.lowerBound, -20)...max(range.upperBound, 60)
                if var soon = ear.shift(sounds, times: times, range: wide, fewest: 2, unfinished: true) {
                    let before = lastSoon
                    lastSoon = soon
                    if range.contains(soon.by), soon.isSoon(after: before, shown: shown + late) {
                        soon.by -= late
                        return soon
                    }
                }
            }
            guard ear.heardSeconds >= 12, var found = ear.shift(sounds, times: times, range: range, stretching: true) else { return nil }
            let before = lastLook
            lastLook = found
            let byItself = ear.heardSeconds >= 24 && (ear.heardSeconds >= 35 ? found.isClear : found.isClearEarly)
            guard byItself || found.isClear(with: before, isWide: range.upperBound - range.lowerBound > 40) else { return nil }
            found.by -= late
            return found
        }
        /// What was heard so far, for a worker that goes on with other lyrics.
        var heard: WordEar.Heard? { ear?.heard }
        /// Which of these lyrics are the ones that are sung, if any are.
        func pick(_ choices: [[LyricLine]], range: ClosedRange<Double>) -> Int? {
            ear?.pick(choices.map { (WordSounds.sounds(of: $0.map(\.text), lexicon: WordModel.lexicon), $0.map(\.time)) }, range: range)?.index
        }
        /// How much later the lines from `line` on are sung than taken to be, going by what was sung after `since`.
        func drift(times: [Double?], line: Int, since: Double) -> Double? {
            guard let ear, times.count == sounds.count else { return nil }
            // A line that is not sung in this version has no time, and no sounds then either.
            let there = times.indices.map { times[$0] == nil ? [] : sounds[$0] }
            var last = 0.0
            let known = times.map { time -> Double in last = max(last, time ?? last); return last }
            guard let found = ear.shift(there, times: known, range: -40...60, since: since, line: line), found.isCertain else { return nil }
            return found.by - (lateness.reduce(0, +) / Double(max(1, lateness.count)))
        }
        func answer(lines: [(time: Double, text: String)], range: ClosedRange<Double>) -> SingingFinder.Answer? {
            finder.answer(lines: lines, range: range)
        }
        func timing(for lines: [LyricLine], answer: SingingFinder.Answer?, range: ClosedRange<Double>) -> SongTiming? {
            finder.timing(for: lines, answer: answer, range: range)
        }
    }

    /// Finds out which of many songs is playing by the sounds of their words.
    private actor Finder {
        private let net: WordNet?
        private let sampleRate: Double
        private var ear: WordEar?
        /// The sounds of each song's words, worked out once.
        private var known: [Int: (name: String, sounds: [[[Int]]], times: [Double])] = [:]

        init(sampleRate: Double) {
            self.sampleRate = sampleRate
            net = WordModel.shared()
        }

        var canHear: Bool { net != nil }

        /// What was heard before is another song's, or from another place.
        func begin(at position: Double) {
            ear = net.map { WordEar(net: $0, sampleRate: sampleRate) }
            ear?.begin(at: position)
        }

        func add(_ samples: [Float]) { _ = ear?.add(samples) }

        func look(among records: [LRCLIBRecord], range: ClosedRange<Double>?) -> (record: LRCLIBRecord, shift: WordEar.Shift)? {
            guard let ear else { return nil }
            ear.peek()
            var songs: [(name: String, sounds: [[[Int]]], times: [Double])] = []
            for record in records {
                if known[record.id] == nil {
                    let lines = LRC.parse(record.syncedLyrics ?? "")
                    let name = ChineseScript.matchKey(LyricsVersions.baseName(record.trackName ?? "\(record.id)"))
                    known[record.id] = (name, WordSounds.sounds(of: lines.map(\.text), lexicon: WordModel.lexicon), lines.map(\.time))
                }
                if let song = known[record.id] { songs.append(song) }
            }
            return ear.recognize(songs, range: range).map { (records[$0.index], $0.shift) }
        }
    }

    /// Listens until one of `candidates`, which can grow meanwhile, is sure to be the song that is playing. `range` as for
    /// `WordEar.recognize`. In a long video the song changes sooner or later, so what was heard is dropped every minute and a half.
    /// Gives the lyrics and how much later than their times they are sung, or why it ended without.
    func recognize(
        range: ClosedRange<Double>?, isLong: Bool, reading: @escaping @MainActor () -> AudioListener.Reading?, candidates: @escaping @MainActor () -> [LRCLIBRecord],
        looked: @escaping @MainActor (_ seconds: Double, _ compared: Int) -> Void
    ) async -> (found: (record: LRCLIBRecord, shift: Double)?, why: String) {
        turn += 1
        let mine = turn
        let ear = MusicEar(slot: 1)
        defer { ear.stop() }
        var finder: Finder?, rate = 0.0, total = 0.0, silent = 0.0
        while !Task.isCancelled, turn == mine {
            guard let start = await playing(reading, ear) else { return (nil, "the song stopped or changed") }
            guard abs(start.rate - 1) < 0.01 else { return (nil, "it is not playing at its normal speed") }
            do { try ear.prepare() } catch { return (nil, "could not listen to the sound: \(error)") }
            if finder == nil || rate != ear.sampleRate {
                finder = Finder(sampleRate: ear.sampleRate)
                rate = ear.sampleRate
            }
            guard let finder, await finder.canHear else { return (nil, "the network for hearing words is missing") }
            let basket = Basket()
            ear.setSink { basket.add($0) }
            guard let from = reading()?.position else { return (nil, "the song stopped or changed") }
            let began = ProcessInfo.processInfo.systemUptime
            await finder.begin(at: from)
            var got = 0.0, next = 26.0
            while !Task.isCancelled, turn == mine {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let now = reading() else { return (nil, "the song changed") }
                let waited = ProcessInfo.processInfo.systemUptime - began
                let samples = basket.take()
                // Paused, moved, or the effects were switched: what comes now belongs somewhere else.
                guard now.playing, abs(now.rate - 1) < 0.01, abs(now.position - from - waited) < 0.6, ear.isCurrent else { break }
                got += Double(samples.count) / ear.sampleRate
                total += Double(samples.count) / ear.sampleRate
                guard abs(got - waited) < 0.6 || waited < 3 else { break }
                silent = samples.contains { abs($0) > 0.001 } ? 0 : silent + 1
                if silent > 45 { return (nil, "it heard only silence") }
                await finder.add(samples)
                guard got >= next else { continue }
                next = got + (isLong ? 20 : got < 60 ? 9 : 15)
                let pool = candidates()
                let found = pool.isEmpty ? nil : await finder.look(among: pool, range: range)
                guard turn == mine, !Task.isCancelled else { return (nil, "stopped") }
                if let found { return ((found.record, found.shift.by), "found") }
                looked(total, pool.count)
                // By then a song among them would have been known, whole minutes before the end.
                if !isLong, got > 150 { return (nil, "none of them fits what is sung") }
                if isLong, got > 95 { break }
            }
            ear.setSink(nil)
        }
        return (nil, "stopped")
    }

    private var turn = 0
    /// What was heard of a song before other lyrics were taken for it.
    private var before: (song: String, heard: WordEar.Heard)?

    /// Listens until the song has been heard long enough. `heard` gets every answer, sure or not, and says whether
    /// to go on; `settled` gets what the whole song says, from when most of it was heard, and again as more is; the
    /// return value is why it ended. With `hearWords`, `words` gets the lines whose words were made out, every twenty
    /// seconds and once more when the song is over, and `shifted` how much later than their times all lines are sung, as soon as that is clear, and `drifted` from which line on they come at yet another time, as after a scene in the middle of a video; `expected` says when each line should be sung as far as is known by then,
    /// and nil for lyrics that are text only. When the words of the song do not fit after most of a minute, `others` is asked for other
    /// lyrics it could have, and if one of them does, `picked` gets its place among them: the caller starts again with those, and
    /// what was heard of `song` until then still counts. With `confirmed`, the words are no longer listened for once those the lyrics came with prove right. When the song is over and hardly any line was where it should be, `whole`
    /// gets where they are without any regard to their times, if that can be told.
    func follow(
        song: String = "",
        lyrics: [LyricLine],
        duration: Double,
        range: ClosedRange<Double>,
        reading: @escaping @MainActor () -> AudioListener.Reading?,
        heard: @escaping @MainActor (SingingFinder.Answer) -> Bool,
        settled: @escaping @MainActor (SongTiming) -> Void,
        hearWords: Bool = false,
        expected: @escaping @MainActor () -> [Double?]? = { nil },
        words: @escaping @MainActor ([Int: WordEar.Line]) -> Void = { _ in },
        shifted: @escaping @MainActor (_ found: WordEar.Shift, _ heard: Double) -> Void = { _, _ in },
        drifted: @escaping @MainActor (_ line: Int, _ by: Double) -> Void = { _, _ in },
        whole: @escaping @MainActor (WordEar.Whole) -> Void = { _ in },
        confirmed: (@MainActor () -> Void)? = nil,
        others: (@MainActor () async -> [[LyricLine]])? = nil,
        picked: @escaping @MainActor (Int) -> Void = { _ in }
    ) async -> String {
        var hearWords = hearWords
        let lines = lyrics.map { (time: $0.time, text: $0.text) }
        // Three quarters of the song: before that a break in the middle cannot be told from a wrong guess.
        let most = max(SingingFinder.shortest, min(duration * 0.75, SingingFinder.longest * 0.75))
        // One song at a time: a new one takes over from the one before.
        turn += 1
        let mine = turn
        let ear = MusicEar(slot: 1)
        defer { ear.stop() }
        var worker: Worker?
        var workerRate = 0.0
        var next = 30.0
        var silent = 0.0
        var isPlaced = false, hasDrifted = false
        // A place found within half a minute is looked at once more later: a chorus can sound like the next one.
        var early: Double?
        let known = before?.song == song && !song.isEmpty ? before?.heard : nil
        before = nil
        // Heard well enough with other lyrics already, there is no need to wait for more.
        var isDue = known != nil
        var choices: [[LyricLine]]?, askedAt = 50.0, lookedAt = 0.0
        // Where the lines were taken to be when that was last known: after the song it cannot be asked any more.
        var places = expected()
        @discardableResult func placeWords(last: Bool) async -> [Int: WordEar.Line] {
            guard hearWords, let worker, last || places != nil else { return [:] }
            if last { await worker.finishWords() }
            var found: [Int: WordEar.Line] = [:]
            if let places { found = await worker.words(times: places) }
            if !found.isEmpty { words(found) }
            // A fifth of the lines not where they should be: perhaps this version leaves some out, or comes at other times.
            let sung = lyrics.lazy.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }.count
            guard last, found.count * 5 < sung * 4, let all = await worker.wholeSong(duration: duration) else { return found }
            if all.lines.count * 10 > found.count * 12 + 20 { whole(all) }
            return found
        }

        while !Task.isCancelled, turn == mine {
            guard let start = await playing(reading, ear) else {
                await placeWords(last: true)
                return "the song stopped or changed"
            }
            // A song that plays faster or slower has its pattern squeezed, which this does not follow.
            guard abs(start.rate - 1) < 0.01 else { return "it is not playing at its normal speed" }
            do { try ear.prepare() } catch { return "could not listen to the sound: \(error)" }
            if worker == nil || workerRate != ear.sampleRate {
                worker = Worker(sampleRate: ear.sampleRate, texts: hearWords ? lyrics.map(\.text) : nil, pace: WordPace.offsets(WordPace.filled(lyrics)), before: known)
                workerRate = ear.sampleRate
            }
            guard let worker else { return "could not start" }
            let basket = Basket()
            ear.setSink { basket.add($0) }
            guard let from = reading()?.position else { return "the song stopped or changed" }
            let began = ProcessInfo.processInfo.systemUptime
            await worker.begin(at: from)
            var got = 0.0

            while !Task.isCancelled, turn == mine {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let now = reading() else {
                    await placeWords(last: true)
                    return "the song changed"
                }
                let waited = ProcessInfo.processInfo.systemUptime - began
                let samples = basket.take()
                // Paused or moved: what comes now belongs somewhere else in the song. The same when the effects were
                // switched on or off, because the sound then comes from another place.
                guard now.playing, abs(now.rate - 1) < 0.01, abs(now.position - from - waited) < 0.6, ear.isCurrent else { break }
                got += Double(samples.count) / ear.sampleRate
                guard abs(got - waited) < 0.6 || waited < 2 else { break }
                let loud = samples.contains { abs($0) > 0.001 }
                silent = loud ? 0 : silent + 0.5
                if silent > 45 { return "it heard only silence" }
                let (seconds, moreWords) = await worker.add(samples)
                // Until the lyrics have their place it is looked at more often, and most at the start: two looks that agree are enough.
                let isEarly = !moreWords && !isDue && hearWords && !isPlaced && places != nil && seconds > 7.5 && seconds < 110 && seconds - lookedAt >= (seconds < 30 ? 2 : seconds < 45 ? 4 : 9)
                if isEarly { await worker.peek() }
                if moreWords || isDue || isEarly {
                    isDue = false
                    lookedAt = seconds
                    places = expected() ?? places
                    // The words themselves say where the lyrics belong long before the pattern of the singing does.
                    if !isPlaced, places != nil, seconds < 200 || known != nil {
                        // How far from their own times the lines are shown now.
                        let off = zip(places ?? [], lyrics).compactMap { place, line in place.map { $0 - line.time } }.sorted()
                        if let found = await worker.shift(times: lyrics.map(\.time), range: range, shown: off.isEmpty ? nil : off[off.count / 2]) {
                            guard turn == mine, !Task.isCancelled else { return "stopped" }
                            isPlaced = true
                            early = seconds < 32 && found.stretch == 1 ? found.by : nil
                            shifted(found, seconds)
                            places = expected() ?? places
                        } else if let others, seconds >= askedAt, seconds < 160 {
                            askedAt = seconds + 35
                            if choices == nil { choices = await others() }
                            guard turn == mine, !Task.isCancelled else { return "stopped" }
                            // These too, in case they only belong further away than was thought.
                            let wide = min(range.lowerBound, -30)...max(range.upperBound, 60)
                            if let choices, let which = await worker.pick([lyrics] + choices, range: wide) {
                                let heard = await worker.heard
                                guard turn == mine, !Task.isCancelled else { return "stopped" }
                                before = heard.map { (song, $0) }
                                picked(which - 1)
                                return which == 0 ? "these lyrics belong further away" : "other lyrics fit what is sung"
                            }
                            guard turn == mine, !Task.isCancelled else { return "stopped" }
                        }
                    }
                    if let placed = early, seconds >= 45 {
                        early = nil
                        if let again = await worker.shift(times: lyrics.map(\.time), range: range), again.stretch == 1, abs(again.by - placed) > 1.5 {
                            guard turn == mine, !Task.isCancelled else { return "stopped" }
                            shifted(again, seconds)
                            places = expected() ?? places
                        }
                    }
                    if isEarly, !isPlaced { continue }
                    let found = await placeWords(last: false)
                    guard turn == mine, !Task.isCancelled else { return "stopped" }
                    // With more of the song heard, whether it is sung a little faster or slower than the lyrics say.
                    if isPlaced, !hasDrifted, let slope = WordEar.slope(of: found, times: lyrics.map(\.time)), let now = expected() {
                        let next = lyrics.indices.filter { lyrics[$0].time > (lyrics[found.keys.max() ?? 0].time) }.prefix(8)
                        let off = next.compactMap { i in now[i].map { abs($0 - slope.sung(lyrics[i].time)) } }.sorted()
                        if off.count >= 3, off[off.count / 2] > 0.6 {
                            shifted(slope, seconds)
                            places = expected() ?? places
                        }
                    }
                    // Two minutes in which the lyrics' own word times were right: they are for the rest too, and hearing is work.
                    if let confirmed, isPlaced, !hasDrifted, seconds >= 100, let now = expected() {
                        let own = lyrics.indices.map { i -> [Double] in
                            guard let time = now[i], lyrics[i].words.count == LineProgress.tokens(lyrics[i].text).count else { return [] }
                            return lyrics[i].words.map { time + $0.time - lyrics[i].time }
                        }
                        if WordEar.confirms(found, own: own) {
                            hearWords = false
                            await worker.stopWords()
                            confirmed()
                            guard turn == mine, !Task.isCancelled else { return "stopped" }
                            continue
                        }
                    }
                    // The lines of the last minute do not fit any more, and the ones before did.
                    if let places, isPlaced || seconds > 90 {
                        let recent = places.indices.filter { i in
                            guard let time = places[i], !lyrics[i].text.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
                            return time > now.position - 55 && time < now.position - 10
                        }
                        let fits = { (i: Int) in (found[i]?.score ?? -9) > -4.5 }
                        if let first = recent.first, recent.count >= 3, recent.filter(fits).count * 4 <= recent.count,
                           let good = found.keys.filter({ $0 < first && fits($0) }).max(), let since = found[good]?.starts.last,
                           let by = await worker.drift(times: places, line: good + 1, since: since), abs(by) > 1.2 {
                            guard turn == mine, !Task.isCancelled else { return "stopped" }
                            hasDrifted = true
                            drifted(good + 1, by)
                        }
                    }
                }
                guard places != nil, seconds >= next, seconds < SingingFinder.longest else { continue }
                next = seconds + (seconds > 240 ? 15 : 10)
                let answer = await worker.answer(lines: lines, range: range)
                guard turn == mine, !Task.isCancelled else { return "stopped" }
                if let answer { guard heard(answer) else { return "done" } }
                if duration > 0, seconds >= most, let timing = await worker.timing(for: lyrics, answer: answer, range: range),
                   turn == mine, !Task.isCancelled {
                    settled(timing)
                }
                // The words go on to the end of the song.
                if seconds >= SingingFinder.longest, !hearWords { return "heard enough" }
            }
            ear.setSink(nil)
            // Played to its end, and perhaps about to start again or to stay on the screen: now is the time to look at it.
            if hearWords, let now = reading(), duration > 60, now.position > duration * 0.95 || now.position < 3 { await placeWords(last: true) }
        }
        return "stopped"
    }

    /// Waits for the song to be playing, however long it is paused; nil when it changes. In a longer pause the sound is
    /// let go of, so nothing listens while nothing plays.
    private func playing(_ reading: @MainActor () -> AudioListener.Reading?, _ ear: MusicEar) async -> AudioListener.Reading? {
        var waited = 0
        while true {
            guard !Task.isCancelled, let now = reading() else { return nil }
            if now.playing { return now }
            waited += 1
            if waited == 20 { ear.stop() }
            try? await Task.sleep(nanoseconds: waited < 240 ? 500_000_000 : 2_000_000_000)
        }
    }
}

/// The networks that make out sung words, read from the app's own files when a song needs them and let go afterwards.
enum WordModel {
    private static let lock = NSLock()
    static let lexicon: WordSounds.Lexicon? = Embedded.sounds.map { WordSounds.Lexicon(text: $0) }
    private static weak var loaded: WordNet?

    static func shared() -> WordNet? {
        lock.lock(); defer { lock.unlock() }
        if let loaded { return loaded }
        guard let data = Embedded.words else { return nil }
        let net = WordNet(model: data)
        loaded = net
        return net
    }

    /// Whether this Mac is plugged in, or has no battery.
    static var isOnMains: Bool {
        let power = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return IOPSGetProvidingPowerSourceType(power).takeUnretainedValue() as String == kIOPMACPowerKey
    }

    private static weak var speechLoaded: SpeechNet?

    /// The large network, on Macs with an Apple chip: the others are too slow for it.
    static func speech() -> SpeechNet? {
        #if arch(arm64)
        lock.lock(); defer { lock.unlock() }
        if let speechLoaded { return speechLoaded }
        guard let file = SpeechModelStore.file else { return nil }
        let net = SpeechNet(file: file)
        speechLoaded = net
        return net
        #else
        return nil
        #endif
    }
}
