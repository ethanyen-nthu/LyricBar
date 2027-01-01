// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Hears when each word of a song's lyrics is sung, while the song plays, from the sound alone.
///
/// The sound goes through `WordNet` twenty seconds at a time and is thrown away; what stays is how likely each speech sound
/// was at every moment. The lyrics say which sounds have to come in which order, and about when, and the likeliest way
/// to fit them all is where the words are. No word has to be recognized, which for singing over a band mostly fails.
///
/// On the 79 songs of JamendoLyrics (English, French, German, Spanish) with line times made worse on purpose, 95% of the words
/// came within 0.3 seconds of where people had marked them, against 53% for the best guess from the line times
/// (`scripts/word-model`).
public final class WordEar {
    /// What was heard of one line.
    public struct Line: Equatable, Sendable {
        /// When each piece of the line starts (`LineProgress.tokens`), in the song.
        public var starts: [Double]
        /// How well the sounds fit: around -2 for clear singing, below -6 for a guess.
        public var score: Double
    }

    static let gridSeconds = WordNet.stepSeconds
    /// Half an hour; nothing longer is a song.
    private static let maximumSteps = Int(1800 / WordNet.stepSeconds)
    /// How loud the songs it was tried on were.
    static let usualLoudness = 0.28
    /// The song is heard as it is, and once more a tenth slower and lower. What one hearing misses the other often gets:
    /// together they leave a third fewer words in the wrong place than the first alone.
    public static let speeds = [1.0, 0.9]

    /// One way of hearing the song.
    fileprivate struct Hearing: Sendable {
        let speed: Double
        var resampler: Resampler
        /// Sound of the stretch being heard, `margin` steps of silence before its start.
        var waiting: [Float] = []
        var waitingFrom = 0.0
        var power = 0.0
        var counted = 0.0
        var likely: [Float] = []
        var isHeard: [Bool] = []

        /// Seconds of the song in one step.
        var grid: Double { WordNet.stepSeconds * speed }
    }

    /// What the large network says about the letters these lyrics have, on steps of its own.
    private struct Reading {
        let net: SpeechNet
        /// The letters asked for (`SpeechNet.letters`), "nothing new" and the gap between words first.
        let chosen: [Int]
        /// How every piece of every line is written, as places in `chosen`.
        let spelled: [[[Int]]]
        var likely: [Float] = []
        var isHeard: [Bool] = []
    }

    private let net: WordNet
    private let sampleRate: Double
    private var hearings: [Hearing]
    private var reading: Reading?
    /// What `together` last said, until more is heard: it is asked several times over.
    private var both: [Float]?
    /// Seconds the large network may take for one stretch.
    private let patience: Double
    /// Whether the large network listens too. It stops when this Mac is too slow for it.
    public var reads: Bool { reading != nil }
    private var isHeard: [Bool] { hearings[0].isHeard }

    /// What was heard so far, whatever lyrics it was compared with: the sounds only.
    public struct Heard: Sendable {
        fileprivate let hearings: [Hearing]
    }

    /// For another ear that goes on with other lyrics for the same song.
    public var heard: Heard { Heard(hearings: hearings) }

    /// With `speech` and the lyrics, the large network listens as well. `before` is what was heard of this song already.
    public init(net: WordNet, sampleRate: Double, speeds: [Double] = WordEar.speeds, speech: SpeechNet? = nil, lyrics: [String] = [], patience: Double = 9, before: Heard? = nil) {
        self.net = net
        self.patience = patience
        self.sampleRate = sampleRate
        if let speech {
            let spelled = speech.spelled(lyrics)
            let chosen = [SpeechNet.nothing, SpeechNet.gap] + Set(spelled.joined().joined()).sorted()
            let places = Dictionary(uniqueKeysWithValues: chosen.enumerated().map { ($0.element, $0.offset) })
            reading = Reading(net: speech, chosen: chosen, spelled: spelled.map { $0.map { $0.compactMap { places[$0] } } })
        }
        hearings = speeds.map { speed in
            var hearing = Hearing(speed: speed, resampler: Resampler(from: sampleRate, to: WordNet.sampleRate / speed))
            if let old = before?.hearings.first(where: { $0.speed == speed }) {
                hearing.power = old.power
                hearing.counted = old.counted
                hearing.likely = old.likely
                hearing.isHeard = old.isHeard
            }
            return hearing
        }
    }

    /// Seconds of the song that were heard.
    public var heardSeconds: Double { Double(isHeard.lazy.filter { $0 }.count) * Self.gridSeconds }

    /// What follows was playing at this place in the song: the start, or after a pause or a jump.
    public func begin(at position: Double) {
        finish()
        for h in hearings.indices {
            hearings[h].resampler = Resampler(from: sampleRate, to: WordNet.sampleRate / hearings[h].speed)
            hearings[h].waiting = [Float](repeating: 0, count: WordNet.margin * WordNet.stride)
            hearings[h].waitingFrom = max(0, position) - Double(WordNet.margin) * hearings[h].grid
        }
    }

    /// Takes the next samples, in one channel. True when that finished another twenty seconds.
    @discardableResult
    public func add(_ samples: [Float]) -> Bool {
        var more = false
        for h in hearings.indices where !hearings[h].waiting.isEmpty {
            hearings[h].waiting += hearings[h].resampler.take(samples)
            while hearings[h].waiting.count >= WordNet.chunk {
                hear(Array(hearings[h].waiting[0..<WordNet.chunk]), steps: WordNet.steps - WordNet.margin, h)
                let used = WordNet.steps - 2 * WordNet.margin
                hearings[h].waiting.removeFirst(used * WordNet.stride)
                hearings[h].waitingFrom += Double(used) * hearings[h].grid
                more = true
            }
        }
        return more
    }

    /// Looks at what is left of the stretch, which the next `begin` does too.
    public func finish() {
        for h in hearings.indices {
            let sound = hearings[h].waiting
            hearings[h].waiting = []
            let steps = sound.count / WordNet.stride
            guard steps > WordNet.margin + 60 else { continue }
            hear(sound + [Float](repeating: 0, count: max(0, WordNet.chunk - sound.count)), steps: min(steps, WordNet.steps), h)
        }
    }

    /// Looks at what there is of the stretch already, before it is whole: it is heard again then. For when waiting would show.
    public func peek() {
        for h in hearings.indices {
            let steps = hearings[h].waiting.count / WordNet.stride
            guard steps > WordNet.margin + 60, steps < WordNet.steps else { continue }
            let (power, counted) = (hearings[h].power, hearings[h].counted)
            let sound = hearings[h].waiting + [Float](repeating: 0, count: max(0, WordNet.chunk - hearings[h].waiting.count))
            // The end of it is cut off in the middle of a sound.
            hear(sound, steps: steps - WordNet.margin / 2, h, isPeek: true)
            (hearings[h].power, hearings[h].counted) = (power, counted)
        }
    }

    private func hear(_ sound: [Float], steps: Int, _ h: Int, isPeek: Bool = false) {
        both = nil
        var sum = 0.0
        for sample in sound { sum += Double(sample * sample) }
        let level = (sum / Double(sound.count)).squareRoot()
        // Silence says nothing about how loud the song is, and nothing about its words.
        guard level > 0.0005 else { return }
        hearings[h].power += sum
        hearings[h].counted += Double(sound.count)
        let gain = Float(min(60, Self.usualLoudness / (hearings[h].power / hearings[h].counted).squareRoot()))
        let (result, voice) = net.hearing(sound.map { $0 * gain })
        if h == 0, !isPeek { read(voice, from: hearings[h].waitingFrom, steps: steps) }
        let first = Int((hearings[h].waitingFrom / hearings[h].grid).rounded())
        for step in WordNet.margin..<max(WordNet.margin, steps) {
            let at = first + step
            guard at >= 0, at < Int(Double(Self.maximumSteps) / hearings[h].speed) else { continue }
            if hearings[h].isHeard.count <= at {
                hearings[h].likely += [Float](repeating: 0, count: (at + 1 - hearings[h].isHeard.count) * WordNet.sounds)
                hearings[h].isHeard += [Bool](repeating: false, count: at + 1 - hearings[h].isHeard.count)
            }
            for s in 0..<WordNet.sounds { hearings[h].likely[at * WordNet.sounds + s] = result[step * WordNet.sounds + s] }
            hearings[h].isHeard[at] = true
        }
    }

    /// The voice of the same stretch, for the large network. It starts at `from` in the song.
    private func read(_ voice: [Float], from: Double, steps: Int) {
        guard var mine = reading else { return }
        // Only one owner at a time, or every stretch would copy all the ones before.
        reading = nil
        let began = ProcessInfo.processInfo.systemUptime
        var resampler = Resampler(from: WordNet.sampleRate, to: SpeechNet.sampleRate)
        let result = mine.net.hear(resampler.take(voice), chosen: mine.chosen), wide = mine.chosen.count
        for step in 0..<(result.count / wide) {
            let inside = Double(step) * SpeechNet.stepSeconds
            guard inside >= Double(WordNet.margin) * Self.gridSeconds, inside < Double(steps) * Self.gridSeconds else { continue }
            let at = Int(((from + inside) / SpeechNet.stepSeconds).rounded())
            guard at >= 0, at < Int(1800 / SpeechNet.stepSeconds) else { continue }
            if mine.isHeard.count <= at {
                mine.likely += [Float](repeating: 0, count: (at + 1 - mine.isHeard.count) * wide)
                mine.isHeard += [Bool](repeating: false, count: at + 1 - mine.isHeard.count)
            }
            for i in 0..<wide { mine.likely[at * wide + i] = result[step * wide + i] }
            mine.isHeard[at] = true
        }
        // It has to be done well before the next stretch.
        if ProcessInfo.processInfo.systemUptime - began < patience { reading = mine }
    }

    /// What all hearings say together, on the steps of the first.
    private func together() -> [Float] {
        if let both { return both }
        var out = hearings[0].likely
        for other in hearings.dropFirst() {
            for at in hearings[0].isHeard.indices where hearings[0].isHeard[at] {
                let there = Int((Double(at) * Self.gridSeconds / other.grid).rounded())
                guard there < other.isHeard.count, other.isHeard[there] else { continue }
                for s in 0..<WordNet.sounds {
                    let a = out[at * WordNet.sounds + s], b = other.likely[there * WordNet.sounds + s]
                    out[at * WordNet.sounds + s] = max(a, b) + log((1 + exp(-abs(a - b))) / 2)
                }
            }
        }
        both = out
        return out
    }

    // MARK: Fitting the words

    /// How strongly a line is drawn to its time, and a piece to where the pace of the line puts it, for each second off; and
    /// what every step of silence inside a line costs.
    static let linePull = 8.0, piecePull = 1.0, silence: Float = 0.2

    /// Where the words of the lines that were heard are. `times` is when each line should come, right to within
    /// `slack` seconds; `sounds` its pieces (`WordSounds`); `pace` how long after its line each piece should start. Lines
    /// nobody heard are left out.
    /// `lines` says which of the lyrics given at the start these are; all of them when nil.
    private func place(_ sounds: [[[Int]]], _ times: [Double], _ pace: [[Double]], _ slack: Double, _ lines: [Int]?, _ likely: [Float], first: [Int: Line]) -> [Int: Line] {
        // How far off all lines are together is no reason to doubt any of them.
        let off = Self.usualMove(first.compactMap { i, line in line.score > -4 ? line.starts.first.map { $0 - times[i] } : nil })
        let moved = times.map { $0 + off }
        return placeAll(sounds, moved, pace: pace, slack, likely, hints: hints(lines ?? Array(sounds.indices), moved, pace, slack))
    }

    /// How far off the lines are together, by the ones that were heard clearly. None when those do not agree: a handful that
    /// fit by chance and say different things would pull the whole song away from where it is. (A rap of 122 lines, eight of
    /// them clear, was moved by 1.3 seconds that way, which left 45% of its words in place instead of 89%.)
    static func usualMove(_ moves: [Double]) -> Double {
        guard moves.count >= 5 else { return 0 }
        let usual = moves.sorted()[moves.count / 2]
        return moves.filter { abs($0 - usual) < 0.6 }.count * 5 >= moves.count * 3 ? usual : 0
    }

    /// The lines worth using, as `place` finds them. Empty when these are not the words that are sung, or not when.
    public func believed(_ sounds: [[[Int]]], times: [Double], pace: [[Double]] = [], slack: Double = 3, lines: [Int]? = nil) -> [Int: Line] {
        let likely = together()
        // Whether these are the right words is asked before anything draws them anywhere.
        let first = placeAll(sounds, times, pace: nil, slack, likely)
        let found = place(sounds, times, pace, slack, lines, likely, first: first)
        guard first.count >= 4 else { return Self.believed(found, times: times) }
        guard let better = margin(first, sounds, { placeAll($0, times, pace: nil, slack, likely) }) else { return Self.believed(found, times: times) }
        // With two opinions even what hardly fits the one is better than a guess.
        return Self.isSung(first, better: better, clear: -3) || better > 0.2 && Self.comesInTime(first, times) ? found.filter { $0.value.score > (reading == nil ? -8 : -12) } : [:]
    }

    /// Whether the lines were heard about when they should come, which nothing draws them to while this is asked. A voice behind
    /// heavy effects fits its own words hardly better than others, but where it fits them best is still where they are
    /// sung. On the seven songs that were hardest to hear, 60 to 87% of a song's own lines came within 0.8 seconds of their
    /// times, and 14 to 55% of another song's.
    static func comesInTime(_ found: [Int: Line], _ times: [Double]) -> Bool {
        guard found.count >= 15 else { return false }
        let offs = found.compactMap { i, line in line.starts.first.map { $0 - times[i] } }.sorted(), usual = offs[offs.count / 2]
        return Double(offs.filter { abs($0 - usual) < 0.8 }.count) > 0.64 * Double(offs.count)
    }

    // MARK: Where the lyrics belong

    /// Where the lyrics belong, as far as the words say: a line is sung at its time times `stretch`, and `by` seconds later.
    public struct Shift: Equatable, Sendable {
        /// Seconds the lines are sung later than their times.
        public var by: Double
        /// How much slower than the lyrics say this version is sung: a cover seldom keeps the speed of the original.
        public var stretch = 1.0
        /// How much better they fit there than anywhere else, all sounds together and for each.
        public var lead: Double
        public var leadPerSound: Double
        /// How many of the sounds are in lines that all ask for the same shift, or lie on the same slope.
        public var agreement: Double

        /// When what the lyrics have at `time` is sung.
        public func sung(_ time: Double) -> Double { time * stretch + by }

        /// Clear enough to say which song this is.
        var isSurely: Bool { stretch == 1 ? lead > 70 && leadPerSound > 0.5 && agreement >= 0.7 : isClear }

        /// Whether two looks, one some seconds after the other, say it together, which is soon enough to matter: neither alone is
        /// sure, but a wrong place seldom stays the same while more is heard. `isWide` when the lyrics could be far from where
        /// they are, as in a video.
        public func isClear(with earlier: Shift?, isWide: Bool) -> Bool {
            guard let earlier, stretch == 1, earlier.stretch == 1, abs(by - earlier.by) < 0.4 else { return false }
            return agreement >= 0.7 && earlier.agreement >= 0.5 && lead > (isWide ? 60 : 45) && leadPerSound > 0.3
        }

        /// The first 45 seconds, when sometimes only a line or two and a part of the next were heard (`shift` with `unfinished`).
        /// `shown` is how much later than their times the lines are shown now. Most lyrics are right to within a second or two already,
        /// so little has to speak for a place that near, and were it wrong, the lines would move by no more than that. Any other
        /// needs much more, or two looks that agree. Tried from three places in each of 48 songs, among all shifts from 20 seconds early to a minute late:
        /// see `scripts/word-model/README.md`.
        public func isSoon(after earlier: Shift?, shown: Double) -> Bool {
            guard stretch == 1 else { return false }
            if abs(by - shown) <= 2.2 { return lead > 12 && agreement >= 0.6 }
            if lead > 60, leadPerSound > 0.5, agreement >= 0.7 { return true }
            guard let earlier, abs(by - earlier.by) < 0.4 else { return false }
            return lead > 40 && leadPerSound > 0.3 && agreement >= 0.75
        }

        /// One look that is enough.
        public var isClear: Bool {
            stretch == 1 ? lead > 90 && leadPerSound > 0.3 && agreement >= 0.7 : lead > 80 && leadPerSound > 0.4 && agreement >= 0.55
        }

        /// The same after less than 35 seconds, when one verse can still pass for another.
        public var isClearEarly: Bool { isClear && leadPerSound > 0.5 }

        /// Enough to move lyrics that were right until now: the song has gone another way.
        public var isCertain: Bool { isClear && lead > 100 && leadPerSound > 0.4 }
    }

    /// How much later than their times the lines are sung, by trying all shifts in `range` on what was heard so far (up to
    /// `until`), and how clearly that beats any other. Nil while there is too little to go by. With `since` only what was
    /// sung after that counts, and only the lines from `line` on: whether the song has gone another way since then.
    /// With `stretching`, lines that come sooner and sooner, or later and later, than their times are followed too.
    public func shift(
        _ sounds: [[[Int]]], times: [Double], range: ClosedRange<Double>, since: Double = 0, line: Int = 0, until: Double = .infinity, stretching: Bool = false, fewest: Int = 3, unfinished: Bool = false
    ) -> Shift? {
        guard sounds.count == times.count, isHeard.contains(true) else { return nil }
        let likely = together(), step = 1.5, usual = usual(likely, since: since, until: until)
        let counts = sounds.map { Double($0.reduce(0) { $0 + $1.count }) }
        let ends = times.indices.map { i in times[(i + 1)...].first { $0 > times[i] } ?? times[i] + 4 }
        let heardTo = heardSpan.map { min($0.upperBound, until) }
        func wasHeard(_ time: Double) -> Bool {
            let at = Int(time / Self.gridSeconds)
            return time > since && time < until && at < isHeard.count && isHeard[at]
        }
        /// The lines that were heard when they are sung at `place(time)`, where they are, and how much better than by chance they fit.
        func trying(slack: Double, _ place: (Double) -> Double) -> (value: Double, sounds: Double, lines: [(i: Int, start: Double, score: Double, sounds: Double)])? {
            var which = times.indices.filter { $0 >= line && counts[$0] > 0 && wasHeard(place(times[$0]) - 0.5) && wasHeard(place(min(ends[$0], times[$0] + 12)) + 0.5) }
            var said = which.map { sounds[$0] }, much = which.map { counts[$0] }
            // Of the line that is being sung, what should have been sung by now.
            if unfinished, let heardTo, let next = times.indices.first(where: { $0 > (which.last ?? -1) && counts[$0] > 0 && place(ends[$0]) + 0.5 > heardTo && place(times[$0]) < heardTo }),
               wasHeard(place(times[next]) - 0.5) {
                let from = place(times[next]), share = (heardTo - 0.4 - from) / max(1, place(min(ends[next], times[next] + 12)) - from)
                let part = Array(sounds[next].prefix(max(0, Int(Double(sounds[next].count) * 0.8 * min(1, max(0, share))))))
                if part.count >= 2 {
                    which.append(next)
                    said.append(part)
                    much.append(Double(part.reduce(0) { $0 + $1.count }))
                }
            }
            guard which.count >= fewest else { return nil }
            let found = placeAll(said, which.map { place(times[$0]) }, pace: nil, slack, likely)
            guard !found.isEmpty else { return nil }
            var value = 0.0, all = 0.0
            for (n, line) in found {
                value += much[n] * (max(line.score, -9) + 3) - 0.8 * said[n].reduce(0) { $0 + $1.reduce(0) { $0 + usual[$1] } }
                all += much[n]
            }
            return (value, all, found.compactMap { n, line in line.starts.first.map { (which[n], $0, line.score, much[n]) } })
        }
        func agreeing(_ lines: [(i: Int, start: Double, score: Double, sounds: Double)], _ place: (Double) -> Double) -> Double {
            lines.reduce(0) { $0 + (abs($1.start - place(times[$1.i])) < 0.5 ? $1.sounds : 0) }
        }
        var tried: [(value: Double, at: Double, sounds: Double, lines: [(i: Int, start: Double, score: Double, sounds: Double)])] = []
        for at in Swift.stride(from: range.lowerBound, through: range.upperBound, by: step) {
            if let one = trying(slack: 1.6, { $0 + at }) { tried.append((one.value, at, one.sounds, one.lines)) }
        }
        tried.sort { $0.value > $1.value }
        guard let best = tried.first, best.value > 0 else { return nil }
        func lead(_ one: (value: Double, at: Double, sounds: Double, lines: [(i: Int, start: Double, score: Double, sounds: Double)])) -> Double {
            let others = tried.filter { abs($0.at - one.at) > 3 * step }
            // Better than two or three other places says nothing.
            return others.count < 5 ? 0 : one.value - max(0, others[0].value)
        }
        // The lines that were heard best; in a song that is hard to hear none is heard well.
        let enough = min(-4, best.lines.map(\.score).sorted()[best.lines.count / 2])
        let moves = best.lines.compactMap { $0.score >= enough ? $0.start - times[$0.i] : nil }.sorted()
        let by = moves.isEmpty ? best.at : moves[moves.count / 2]
        let plain = Shift(by: by, lead: lead(best), leadPerSound: lead(best) / max(best.sounds, 1), agreement: agreeing(best.lines) { $0 + by } / max(best.sounds, 1))
        guard stretching else { return plain }

        // The lines of a version sung at another speed are each heard near one of the shifts, and lie on a slope.
        var fits: [(value: Double, shift: Shift)] = []
        for one in tried.prefix(4) where one.value > 0 {
            guard let slope = Self.slope(one.lines.filter { $0.score > -4 }.map { (times[$0.i], $0.start, counts[$0.i]) }),
                  let again = trying(slack: 1, { $0 * slope.stretch + slope.by }) else { continue }
            let agreement = agreeing(again.lines) { $0 * slope.stretch + slope.by } / max(again.sounds, 1)
            fits.append((again.value, Shift(by: slope.by, stretch: slope.stretch, lead: lead(one), leadPerSound: lead(one) / max(one.sounds, 1), agreement: agreement)))
        }
        guard let fit = fits.max(by: { $0.value < $1.value })?.shift, fit.isClear else { return plain }
        // Lines that agree on one shift as they are need no slope, which so few of them would only guess at.
        return plain.isClear && (abs(fit.stretch - 1) < Self.smallestStretch || plain.agreement >= fit.agreement) ? plain : fit
    }

    /// How well each sound fits some place or other of what was heard anyway: one that comes all the time says little about where a
    /// line is. With this taken into account the right place came first in 30 of 39 tries after 14 seconds, without it in 17 of 32.
    private func usual(_ likely: [Float], since: Double, until: Double) -> [Double] {
        let wide = Int(1 / Self.gridSeconds)
        var sums = [Double](repeating: 0, count: WordNet.sounds), count = 0.0
        var from = max(isHeard.firstIndex(of: true) ?? 0, Int(since / Self.gridSeconds))
        while from < isHeard.count, Double(from) * Self.gridSeconds < until {
            defer { from += wide / 2 }
            guard isHeard[from] else { continue }
            count += 1
            for s in 0..<WordNet.sounds {
                var top: Float = -14
                for at in from..<min(isHeard.count, from + wide) where isHeard[at] { top = max(top, likely[at * WordNet.sounds + s]) }
                sums[s] += exp(Double(top))
            }
        }
        return sums.map { max(-14, log(max($0, 1e-9) / max(count, 1))) }
    }

    /// A version is only called slower or faster from here on: it makes three seconds in four minutes.
    static let smallestStretch = 0.012

    /// The straight line most of these places lie on: `sung` is about `time * stretch + by`. Nil when too few do.
    static func slope(_ places: [(time: Double, sung: Double, weight: Double)]) -> (stretch: Double, by: Double)? {
        guard places.count >= 4 else { return nil }
        var best: (value: Double, stretch: Double, by: Double)?
        for n in 0...50 {
            let stretch = 0.88 + Double(n) * 0.005
            let rest = places.map { $0.sung - $0.time * stretch }, by = rest.sorted()[rest.count / 2]
            let value = zip(places, rest).reduce(0.0) { $0 + (abs($1.1 - by) < 0.4 ? $1.0.weight : 0) } - 30 * abs(stretch - 1)
            if best.map({ value > $0.value }) ?? true { best = (value, stretch, by) }
        }
        guard let best else { return nil }
        let near = places.filter { abs($0.sung - $0.time * best.stretch - best.by) < 0.5 }
        guard near.count >= 4, let first = near.map(\.time).min(), let last = near.map(\.time).max(), last - first > 15 else { return (best.stretch, best.by) }
        let all = near.reduce(0) { $0 + $1.weight }
        let x = near.reduce(0) { $0 + $1.time * $1.weight } / all, y = near.reduce(0) { $0 + $1.sung * $1.weight } / all
        let over = near.reduce(0) { $0 + $1.weight * ($1.time - x) * ($1.sung - y) }, under = near.reduce(0) { $0 + $1.weight * ($1.time - x) * ($1.time - x) }
        let exact = over / under
        return (0.87...1.15).contains(exact) ? (exact, y - x * exact) : (best.stretch, best.by)
    }

    /// The speed this version is sung at, from lines whose words were heard over a longer stretch. Nil when they do not lie on
    /// one slope, as when a verse is left out.
    public static func slope(of heard: [Int: Line], times: [Double]) -> Shift? {
        let places = heard.compactMap { i, line -> (time: Double, sung: Double, weight: Double)? in
            guard line.score > -4, times.indices.contains(i), let first = line.starts.first else { return nil }
            return (times[i], first, 1)
        }
        guard places.count >= 10, let from = places.map(\.time).min(), let to = places.map(\.time).max(), to - from > 50, let slope = slope(places) else { return nil }
        let near = Double(places.filter { abs($0.sung - $0.time * slope.stretch - slope.by) < 0.5 }.count) / Double(places.count)
        guard near >= 0.7 else { return nil }
        return Shift(by: slope.by, stretch: slope.stretch, lead: 0, leadPerSound: 0, agreement: near)
    }

    /// Whether the word times the lyrics came with are the ones that are sung, so that there is nothing to learn from the rest of
    /// the song. `own` is when each piece should be sung by those times; empty for a line that came without.
    public static func confirms(_ heard: [Int: Line], own: [[Double]]) -> Bool {
        var compared = 0, right = 0
        for (i, line) in heard where line.score > -4 {
            guard own.indices.contains(i), own[i].count >= 2, own[i].count == line.starts.count else { continue }
            let off = zip(line.starts, own[i]).map { abs($0 - $1) }.sorted()
            compared += 1
            if off[off.count / 2] < 0.2 { right += 1 }
        }
        return compared >= 14 && right * 20 >= compared * 17
    }

    /// Which of several lyrics are the ones that are sung, and where they belong: the ones that fit far better than any others.
    /// Nil when none does.
    public func pick(_ choices: [(sounds: [[[Int]]], times: [Double])], range: ClosedRange<Double>) -> (index: Int, shift: Shift)? {
        let found = choices.enumerated().compactMap { n, one in shift(one.sounds, times: one.times, range: range, stretching: true).map { (index: n, shift: $0) } }
        guard let best = found.filter({ $0.shift.isCertain }).max(by: { $0.shift.lead < $1.shift.lead }) else { return nil }
        return best
    }

    /// From when to when this song was heard, with what was missed in between.
    var heardSpan: ClosedRange<Double>? {
        guard let first = isHeard.firstIndex(of: true), let last = isHeard.lastIndex(of: true) else { return nil }
        return Double(first) * Self.gridSeconds...Double(last + 1) * Self.gridSeconds
    }

    /// Which of many songs is playing, and where it is, for when nothing is known of either: a part of a long video, or a name
    /// that leads to no lyrics. `range` says how much later than their times the lines can be sung; nil when that can be
    /// anything. Songs with the same name are one song. More has to speak for a song than in `pick`: there any of a few lyrics
    /// was likely, here every one of them is likely wrong.
    public func recognize(_ songs: [(name: String, sounds: [[[Int]]], times: [Double])], range: ClosedRange<Double>? = nil) -> (index: Int, shift: Shift)? {
        guard let span = heardSpan else { return nil }
        var best: (index: Int, shift: Shift)?, second = 0.0
        for (n, song) in songs.enumerated() {
            guard let first = song.times.first, let last = song.times.last, last > first else { continue }
            let anywhere = (span.lowerBound - last)...max(span.lowerBound - last, span.upperBound - first)
            guard let found = shift(song.sounds, times: song.times, range: range ?? anywhere, stretching: range != nil) else { continue }
            if let one = best, songs[one.index].name == song.name {
                if found.lead > one.shift.lead { best = (n, found) }
            } else if found.lead > (best?.shift.lead ?? 0) {
                second = max(second, best?.shift.lead ?? 0)
                best = (n, found)
            } else {
                second = max(second, found.lead)
            }
        }
        guard let best, best.shift.isSurely, best.shift.lead > 1.5 * second else { return nil }
        return best
    }

    /// How much better the lines fit than the same lines in another order do. How well singing fits its words at all differs
    /// from song to song: a voice through a distorter fits badly even with the right words, and a clear one passably
    /// with the wrong ones. But the right words in the wrong place never fit better than chance.
    private func margin(_ found: [Int: Line], _ sounds: [[[Int]]], _ place: ([[[Int]]]) -> [Int: Line]) -> Double? {
        func mean(_ lines: [Int: Line]) -> Double { lines.isEmpty ? -9 : lines.values.reduce(0) { $0 + $1.score } / Double(lines.count) }
        // Among the lines that were heard: the rest of the song would otherwise come into it.
        let heard = found.keys.sorted()
        // Verses that come back would only be compared with themselves.
        let ways = [2, 3, 5, 7, heard.count].map { max(1, heard.count / $0) }.filter { by in
            heard.indices.lazy.filter { sounds[heard[$0]] == sounds[heard[($0 + by) % heard.count]] }.count * 5 <= heard.count
        }
        guard !ways.isEmpty else { return nil }
        let chance = ways.prefix(2).map { by -> Double in
            var mixed = [[[Int]]](repeating: [], count: sounds.count)
            for (n, i) in heard.enumerated() { mixed[i] = sounds[heard[(n + by) % heard.count]] }
            return mean(place(mixed))
        }
        return mean(found) - (chance.max() ?? 0)
    }

    /// Whether these words are what is sung. On 79 songs, 78 were told from the lyrics of another song this way, and none of 158
    /// wrong ones passed. A song that says much the same all through fits as well in any order; `clear` is for those.
    /// `better` nil: there was no other order to compare with.
    static func isSung(_ found: [Int: Line], better: Double?, clear: Double) -> Bool {
        let scores = found.values.map(\.score).sorted()
        guard !scores.isEmpty else { return false }
        return (better ?? 0) > 0.4 || scores[scores.count / 2] > clear
    }

    /// `pace` nil: nothing is drawn anywhere.
    private func placeAll(_ sounds: [[[Int]]], _ times: [Double], pace: [[Double]]?, _ slack: Double, _ likely: [Float], hints: [Place: Hint] = [:]) -> [Int: Line] {
        var out: [Int: Line] = [:]
        for stretch in Self.stretches(isHeard, grid: Self.gridSeconds) { place(sounds, times, pace, slack, likely, in: stretch, hints: hints, into: &out) }
        return out
    }

    /// The parts that were heard. Two with a second or less between them are one.
    private static func stretches(_ isHeard: [Bool], grid: Double) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = [], from = 0
        while let start = isHeard[from...].firstIndex(of: true) {
            var end = start, at = start
            while at < isHeard.count, at - end <= Int(1 / grid) { if isHeard[at] { end = at }; at += 1 }
            from = min(end + 1, isHeard.count)
            out.append(start...end)
        }
        return out
    }

    // MARK: Two opinions

    struct Place: Hashable {
        var line: Int
        var piece: Int
    }

    /// Where the large network thinks a piece starts: what starting it costs from step `from` on, on the small one's steps.
    struct Hint {
        var from: Int
        var costs: [Float]
    }

    /// What it costs at most when the large network does not hear a piece start there at all.
    private static let doubt = 0.05

    private func hints(_ which: [Int], _ times: [Double], _ pace: [[Double]], _ slack: Double) -> [Place: Hint] {
        guard let reading, which.count == times.count, which.allSatisfy({ reading.spelled.indices.contains($0) }) else { return [:] }
        let sounds = which.map { reading.spelled[$0] }, grid = SpeechNet.stepSeconds, wide = reading.chosen.count
        var out: [Place: Hint] = [:]
        for range in Self.stretches(reading.isHeard, grid: grid) {
            let (symbols, owners) = Self.symbols(sounds, times, pace, slack, in: range, grid: grid, gap: 1, silence: 0.1, unit: 0.29)
            guard !symbols.isEmpty else { continue }
            var wanted = [Bool](repeating: false, count: symbols.count), last: (Int, Int)?
            for (n, owner) in owners.enumerated() where owner.piece >= 0 {
                if last.map({ $0 != owner }) ?? true { wanted[n] = true }
                last = owner
            }
            let found = Self.chances(reading.likely, wide: wide, from: range.lowerBound, steps: range.count, symbols, wanted: wanted)
            for (n, chances) in found {
                let place = Place(line: owners[n].line, piece: owners[n].piece)
                guard out[place] == nil else { continue }
                // Two steps either way count as the same moment.
                var sums = [Double](repeating: 0, count: chances.count + 1)
                for i in chances.indices { sums[i + 1] = sums[i] + chances[i] }
                let begins = Double(range.lowerBound + symbols[n].low) * grid
                let from = Int((begins / Self.gridSeconds).rounded(.down)), count = Int(Double(chances.count) * grid / Self.gridSeconds) + 2
                let costs = (0..<count).map { i -> Float in
                    let at = Int(((Double(from + i) * Self.gridSeconds - begins) / grid).rounded())
                    let a = min(max(at - 2, 0), chances.count), b = min(max(at + 3, 0), chances.count)
                    return Float(-log(min(1, max(0, sums[b] - sums[a])) * (1 - Self.doubt) + Self.doubt))
                }
                out[place] = Hint(from: from, costs: costs)
            }
        }
        return out
    }

    /// For each wanted symbol, how likely it is to start at each step from its `low` on, given all that has to come before and
    /// after it. Nothing when the symbols do not fit at all.
    static func chances(_ likely: [Float], wide: Int, from: Int, steps: Int, _ symbols: [Symbol], wanted: [Bool]) -> [Int: [Double]] {
        let states = symbols.count * 2 + 1
        // The states that can be reached at each step: the symbols whose time has come and is not over.
        var low = [Int](repeating: 0, count: steps), high = low, offsets = [Int](repeating: 0, count: steps + 1)
        var shut = 0, open = 0
        for t in 0..<steps {
            while shut < symbols.count, symbols[shut].high < t { shut += 1 }
            while open < symbols.count, symbols[open].low <= t { open += 1 }
            low[t] = shut * 2
            high[t] = min(states - 1, open * 2)
            guard high[t] >= low[t] else { return [:] }
            offsets[t + 1] = offsets[t] + high[t] - low[t] + 1
        }
        let quiet = symbols.map { exp(-Double($0.silence)) }
        func sound(_ t: Int, _ s: Int) -> Double {
            let n = s / 2
            if s & 1 == 1 { return exp(Double(max(-14, likely[(from + t) * wide + symbols[n].sound]))) }
            return exp(Double(max(-14, likely[(from + t) * wide]))) * (n == 0 ? 1 : quiet[n - 1])
        }
        func start(_ t: Int, _ n: Int) -> Double { symbols[n].pull > 0 ? exp(-Double(abs(Float(t) - symbols[n].centre) * symbols[n].pull)) : 1 }
        var before = [Double](repeating: 0, count: offsets[steps])
        for t in 0..<steps {
            var sum = 0.0
            for s in low[t]...high[t] {
                var way: Double
                if t == 0 { way = s <= 1 ? 1 : 0 } else {
                    func old(_ s: Int) -> Double { s >= low[t - 1] && s <= high[t - 1] ? before[offsets[t - 1] + s - low[t - 1]] : 0 }
                    way = old(s)
                    let isSound = s & 1 == 1, n = s / 2
                    let begin = s > 0 ? old(s - 1) + (isSound && s > 1 && symbols[n].sound != symbols[n - 1].sound ? old(s - 2) : 0) : 0
                    if begin > 0 { way += begin * (isSound ? start(t, n) : 1) }
                }
                let value = way > 0 ? way * sound(t, s) : 0
                before[offsets[t] + s - low[t]] = value
                sum += value
            }
            guard sum > 0 else { return [:] }
            for i in offsets[t]..<offsets[t + 1] { before[i] /= sum }
        }
        var out: [Int: [Double]] = [:]
        for (n, symbol) in symbols.enumerated() where wanted[n] { out[n] = [Double](repeating: 0, count: max(0, min(steps - 1, symbol.high) - symbol.low + 1)) }
        // Going back: how well what follows fits, from each state on.
        var after = [Double](repeating: 0, count: high[steps - 1] - low[steps - 1] + 1)
        for s in max(low[steps - 1], states - 2)...max(low[steps - 1], states - 1) where s <= high[steps - 1] { after[s - low[steps - 1]] = 1 }
        for t in Swift.stride(from: steps - 1, through: 1, by: -1) {
            let a = low[t], b = high[t]
            func old(_ s: Int) -> Double { s >= low[t - 1] && s <= high[t - 1] ? before[offsets[t - 1] + s - low[t - 1]] : 0 }
            var here = [Double](repeating: 0, count: b - a + 1), whole = 0.0
            for s in a...b where after[s - a] > 0 {
                here[s - a] = after[s - a] * sound(t, s)
                whole += before[offsets[t] + s - a] * after[s - a]
            }
            guard whole > 0 else { return [:] }
            // `before` was divided by its sum at every step, so the parts are brought to one again.
            var parts = 0.0
            var begins: [(Int, Double)] = []
            for s in a...b where here[s - a] > 0 {
                let isSound = s & 1 == 1, n = s / 2
                let begin = (s > 0 ? old(s - 1) + (isSound && s > 1 && symbols[n].sound != symbols[n - 1].sound ? old(s - 2) : 0) : 0) * (isSound ? start(t, n) : 1) * here[s - a]
                parts += old(s) * here[s - a] + begin
                if isSound, wanted[n], begin > 0 { begins.append((n, begin)) }
            }
            guard parts > 0 else { return [:] }
            for (n, begin) in begins where t >= symbols[n].low && t - symbols[n].low < out[n]?.count ?? 0 { out[n]?[t - symbols[n].low] = begin / parts }
            var next = [Double](repeating: 0, count: high[t - 1] - low[t - 1] + 1), top = 0.0
            for s in low[t - 1]...high[t - 1] {
                func to(_ s: Int) -> Double { s >= a && s <= b ? here[s - a] : 0 }
                var sum = to(s)
                if s + 1 < states { sum += to(s + 1) * ((s + 1) & 1 == 1 ? start(t, (s + 1) / 2) : 1) }
                if s & 1 == 1, s + 2 < states, symbols[s / 2 + 1].sound != symbols[s / 2].sound { sum += to(s + 2) * start(t, s / 2 + 1) }
                next[s - low[t - 1]] = sum
                top = max(top, sum)
            }
            guard top > 0 else { return [:] }
            for i in next.indices { next[i] /= top }
            after = next
        }
        return out
    }

    /// A whole song's lyrics, placed by ear alone.
    public struct Whole: Equatable, Sendable {
        public var lines: [Int: Line]
        /// The lines nobody sings in this version, as on television, where a verse is often left out.
        public var absent: Set<Int>

        public init(lines: [Int: Line], absent: Set<Int> = []) {
            self.lines = lines
            self.absent = absent
        }
    }

    /// Where the words are with nothing known about when they come: lyrics that are text only, or timed to quite another
    /// version. The order of the lines has to be right, and most of the song heard; lines may be missing. Nil when it
    /// cannot be trusted.
    public func placeFreely(_ sounds: [[[Int]]], duration: Double) -> Whole? {
        guard duration > 45, let first = isHeard.firstIndex(of: true), let last = isHeard.lastIndex(of: true) else { return nil }
        let steps = Int(duration / Self.gridSeconds)
        let sung = sounds.indices.filter { i in sounds[i].contains { !$0.isEmpty } }
        // What was not heard at the start or the end is mostly music, but not much of it may be missing.
        guard isHeard.lazy.filter({ $0 }).count * 100 >= steps * 88, first * 100 <= steps * 8, sung.count >= 8 else { return nil }
        var likely = together()
        for at in first...last where !isHeard[at] {
            for s in 0..<WordNet.sounds { likely[at * WordNet.sounds + s] = s == WordSounds.nothing ? 0 : -14 }
        }
        /// The lines as they are, or in another order to compare with: what each is worth, left out or not.
        func value(_ order: [Int]) -> (mean: Double, lines: [Int: Line]) {
            let lines = leavingOut(order.map { sounds[$0] }, likely, in: first...last)
            let sum = order.indices.reduce(0.0) { $0 + max(lines[$1]?.score ?? -Self.leftOut, -Self.leftOut) }
            return (sum / Double(order.count), lines)
        }
        let found = value(sung)
        let ways = [2, 3, 5, 7].map { max(1, sung.count / $0) }.filter { by in
            sung.indices.lazy.filter { sounds[sung[$0]] == sounds[sung[($0 + by) % sung.count]] }.count * 5 <= sung.count
        }
        let chance = ways.prefix(2).map { by in value(sung.indices.map { sung[($0 + by) % sung.count] }).mean }.max()
        // Another song's lyrics came to 0.12 at most, a song's own to more than 0.2 in 77 of 79.
        guard found.lines.count >= 8, chance.map({ found.mean - $0 > 0.2 }) ?? (found.mean > -2.4) else { return nil }
        var out = Whole(lines: Dictionary(uniqueKeysWithValues: found.lines.map { (sung[$0.key], $0.value) }))
        // Now that it is known about when each line comes, the large network is asked as well.
        if reading != nil {
            let order = out.lines.keys.sorted(), times = order.map { out.lines[$0]?.starts.first ?? 0 }
            for (n, line) in placeAll(order.map { sounds[$0] }, times, pace: [], 3, likely, hints: hints(order, times, [], 3)) { out.lines[order[n]] = line }
        }
        // One line alone is more likely sung in a way that was not made out.
        for n in sung.indices where found.lines[n] == nil {
            if (n > 0 && found.lines[n - 1] == nil) || (n + 1 < sung.count && found.lines[n + 1] == nil) { out.absent.insert(sung[n]) }
        }
        return out
    }

    /// What leaving out lines costs, once and for each of their sounds. On songs with a third of the lines cut away it
    /// left out nine in ten of those, and one line in a hundred of whole songs.
    private static let leaving: Float = 60, leftOut = 7.0

    /// The lines in their order, anywhere in the song, some perhaps not at all.
    private func leavingOut(_ sounds: [[[Int]]], _ likely: [Float], in range: ClosedRange<Int>) -> [Int: Line] {
        var symbols: [Symbol] = [], owners: [(line: Int, piece: Int)] = []
        var opens: [Bool] = [], closes: [Bool] = [], before: [Float] = [], after: [Float] = []
        var count: Float = 0
        for (i, line) in sounds.enumerated() {
            var begun = false
            for (j, piece) in line.enumerated() where !piece.isEmpty {
                if !symbols.isEmpty {
                    symbols.append(Symbol(sound: WordSounds.gap, low: 0, high: range.count, silence: begun ? Self.silence : 0))
                    owners.append((i, -1)); opens.append(false); closes.append(false); before.append(count); after.append(count)
                }
                for sound in piece {
                    symbols.append(Symbol(sound: sound, low: 0, high: range.count, silence: Self.silence))
                    owners.append((i, j)); opens.append(!begun); closes.append(false); before.append(count)
                    count += 1
                    after.append(count)
                    begun = true
                }
            }
            if begun { symbols[symbols.count - 1].silence = 0; closes[closes.count - 1] = true }
        }
        guard !symbols.isEmpty else { return [:] }
        let states = symbols.count * 2 + 1, kinds = WordNet.sounds, never = -Float.greatestFiniteMagnitude / 4, each = Float(Self.leftOut)
        var old = [Float](repeating: never, count: states + 1), now = old
        // For every step and state how many states back it came from; more than one byte holds are kept apart.
        var ways = [UInt8](repeating: 0, count: range.count * states)
        var leaps: [Int: Int] = [:]
        likely.withUnsafeBufferPointer { likely in
            ways.withUnsafeMutableBufferPointer { ways in
                for t in 0..<range.count {
                    let at = (range.lowerBound + t) * kinds
                    // The best end of a line so far, as if every sound up to there had been worth `each`.
                    var run = old[0], runs = 0
                    for s in 0..<states {
                        let n = s / 2, isSound = s & 1 == 1
                        var best = old[s], way = 0
                        if t == 0 {
                            best = s <= 1 ? 0 : never
                            if isSound, n > 0, opens[n] { best = -Self.leaving - each * before[n]; way = s }
                        } else {
                            if s > 0, old[s - 1] > best { best = old[s - 1]; way = 1 }
                            if isSound, s > 1, symbols[n].sound != symbols[n - 1].sound, old[s - 2] > best { best = old[s - 2]; way = 2 }
                            if isSound, opens[n] {
                                let leap = run - Self.leaving - each * before[n]
                                if leap > best { best = leap; way = s - runs }
                            }
                            if isSound, closes[n] {
                                let end = max(old[s], old[s + 1]) + each * after[n]
                                if end > run { run = end; runs = old[s] > old[s + 1] ? s : s + 1 }
                            }
                        }
                        if way < 3 { ways[t * states + s] = UInt8(way) } else { ways[t * states + s] = 3; leaps[t * states + s] = way }
                        let own = max(-14, likely[at + (isSound ? symbols[n].sound : WordSounds.nothing)])
                        now[s] = best <= never / 2 ? never : best + own - (isSound || n == 0 ? 0 : symbols[n - 1].silence)
                    }
                    swap(&old, &now)
                }
            }
        }
        var s = 0, best = never
        for n in symbols.indices where closes[n] {
            let rest = after[n] < count ? Self.leaving + each * (count - after[n]) : 0
            for end in [2 * n + 1, 2 * n + 2] where old[end] - rest > best { best = old[end] - rest; s = end }
        }
        guard best > never / 2 else { return [:] }
        var firstStep = [Int](repeating: -1, count: symbols.count), lastStep = firstStep
        for t in Swift.stride(from: range.count - 1, through: 0, by: -1) {
            if s & 1 == 1 {
                firstStep[s / 2] = t
                if lastStep[s / 2] < 0 { lastStep[s / 2] = t }
            }
            guard t > 0 else { break }
            let way = ways[t * states + s]
            s -= way == 3 ? leaps[t * states + s] ?? 0 : Int(way)
        }
        var found: [ClosedRange<Int>?] = []
        for n in symbols.indices { found.append(firstStep[n] >= 0 ? firstStep[n]...lastStep[n] : nil) }
        return Self.lines(found, symbols, owners, sounds, likely, from: range.lowerBound)
    }

    private func place(
        _ sounds: [[[Int]]], _ times: [Double], _ pace: [[Double]]?, _ slack: Double, _ likely: [Float], in range: ClosedRange<Int>, hints: [Place: Hint], into out: inout [Int: Line]
    ) {
        var (symbols, owners) = Self.symbols(sounds, times, pace, slack, in: range, grid: Self.gridSeconds, gap: WordSounds.gap, silence: Self.silence, unit: 0.38)
        guard !symbols.isEmpty else { return }
        var last: (Int, Int)?
        for (n, owner) in owners.enumerated() where owner.piece >= 0 {
            if last.map({ $0 != owner }) ?? true { symbols[n].hint = hints[Place(line: owner.line, piece: owner.piece)].map { Hint(from: $0.from - range.lowerBound, costs: $0.costs) } }
            last = owner
        }
        guard let found = Self.fit(likely, from: range.lowerBound, steps: range.count, symbols) else { return }

        for (i, line) in Self.lines(found, symbols, owners, sounds, likely, from: range.lowerBound) {
            if let old = out[i], old.score >= line.score { continue }
            out[i] = line
        }
    }

    /// The sounds of all lines that come in this stretch, one after the other, with when each may and should come. For every symbol
    /// also the line and the piece it belongs to, -1 for the gap before a piece. `unit` is how many seconds a sound usually has.
    private static func symbols(
        _ sounds: [[[Int]]], _ times: [Double], _ pace: [[Double]]?, _ slack: Double, in range: ClosedRange<Int>, grid: Double, gap: Int, silence: Float, unit: Double
    ) -> (symbols: [Symbol], owners: [(line: Int, piece: Int)]) {
        let first = Double(range.lowerBound) * grid, last = Double(range.upperBound) * grid
        guard last - first > 8 else { return ([], []) }
        var symbols: [Symbol] = [], owners: [(line: Int, piece: Int)] = []
        for i in sounds.indices where sounds[i].contains(where: { !$0.isEmpty }) {
            guard times[i] > first - 0.3 else { continue }
            let next = times[(i + 1)...].first { $0 > times[i] } ?? times[i] + 12
            let until = min(next, times[i] + 12)
            guard min(until, times[i] + 4) < last + 0.3 else { continue }
            let a = Int(((times[i] - slack) / grid).rounded(.down)) - range.lowerBound
            let b = Int(((until + slack) / grid).rounded(.up)) - range.lowerBound
            // A line with much more time than its sounds need is sung slowly: silence in it is nothing odd, and its pace anyone's guess.
            let ease = Float(min(1, unit * Double(sounds[i].reduce(0) { $0 + $1.count }) / max(0.3, until - times[i])))
            var begun = false
            for (j, piece) in sounds[i].enumerated() where !piece.isEmpty {
                // Chinese and Japanese are written without spaces, but the gap between pieces may be silent anyway.
                if !symbols.isEmpty {
                    symbols.append(Symbol(sound: gap, low: a, high: b, silence: begun ? silence * ease : 0))
                    owners.append((i, -1))
                }
                for (k, sound) in piece.enumerated() {
                    var symbol = Symbol(sound: sound, low: a, high: b, silence: silence * ease)
                    if let pace, k == 0 {
                        let after = pace.indices.contains(i) && pace[i].count == sounds[i].count ? pace[i][j] - pace[i][0] : nil
                        if !begun || after != nil {
                            symbol.centre = Float((times[i] + (begun ? after ?? 0 : 0)) / grid) - Float(range.lowerBound)
                            symbol.pull = Float((begun ? piecePull * Double(ease) : linePull) * grid)
                        }
                    }
                    symbols.append(symbol)
                    owners.append((i, j))
                    begun = true
                }
            }
            // After a line it may be silent for as long as it likes.
            symbols[symbols.count - 1].silence = 0
        }
        for n in symbols.indices.dropFirst() {
            symbols[n].low = max(symbols[n].low, symbols[n - 1].low)
            symbols[n].high = max(symbols[n].high, symbols[n - 1].high)
        }
        // None may have to come before the start.
        for n in symbols.indices { symbols[n].low = max(0, symbols[n].low) }
        return (symbols, owners)
    }

    /// When the pieces of each line start and how well they fit, from the steps their sounds take.
    private static func lines(
        _ found: [ClosedRange<Int>?], _ symbols: [Symbol], _ owners: [(line: Int, piece: Int)], _ sounds: [[[Int]]], _ likely: [Float], from: Int
    ) -> [Int: Line] {
        var sums: [Int: (sum: Double, count: Int)] = [:]
        var starts: [Int: [Int: Int]] = [:]
        for (n, owner) in owners.enumerated() where owner.piece >= 0 {
            guard let steps = found[n] else { continue }
            var best = -Float.infinity
            for t in steps { best = max(best, likely[(from + t) * WordNet.sounds + symbols[n].sound]) }
            sums[owner.line, default: (0, 0)].sum += Double(max(best, -14))
            sums[owner.line, default: (0, 0)].count += 1
            if starts[owner.line]?[owner.piece] == nil { starts[owner.line, default: [:]][owner.piece] = from + steps.lowerBound }
        }
        var out: [Int: Line] = [:]
        for (i, total) in sums {
            guard let own = starts[i], let begins = own.values.min() else { continue }
            // A piece without a sound (a comma of its own) starts with the one before it.
            var row: [Double] = [], at = begins
            for j in sounds[i].indices {
                at = own[j] ?? at
                row.append(Double(at) * gridSeconds)
            }
            out[i] = Line(starts: row, score: total.sum / Double(total.count))
        }
        return out
    }

    /// A speech sound that has to come, and when.
    struct Symbol {
        var sound: Int
        /// The steps it may sound in.
        var low: Int
        var high: Int
        /// What every step of nothing new after it costs.
        var silence: Float = 0
        /// Where it should start, and what every step away from there costs.
        var centre: Float = 0
        var pull: Float = 0
        /// What starting it costs, by somebody else's opinion.
        var hint: Hint?

        func cost(at t: Int) -> Float {
            var cost = pull > 0 ? abs(Float(t) - centre) * pull : 0
            if let hint, let most = hint.costs.last { cost += t >= hint.from && t - hint.from < hint.costs.count ? hint.costs[t - hint.from] : max(most, 3) }
            return cost
        }
    }

    /// The likeliest way for `symbols` to follow each other through the steps, each with "nothing new" after it as long as
    /// need be, and each only between its `low` and `high`: the steps each symbol takes. Nil when there is no way.
    static func fit(_ likely: [Float], from: Int, steps: Int, _ symbols: [Symbol]) -> [ClosedRange<Int>]? {
        let states = symbols.count * 2 + 1, kinds = WordNet.sounds, never = -Float.greatestFiniteMagnitude / 4
        var before = [Float](repeating: never, count: states), now = before
        // Only the states that can be reached at each step are kept: a song has thousands of steps and of symbols.
        var firstState = [Int](repeating: 0, count: steps)
        var rows: [[UInt8]] = []
        rows.reserveCapacity(steps)
        var open = 0, shut = 0
        for t in 0..<steps {
            // Symbols whose time is over, and symbols whose time has come.
            while shut < symbols.count, symbols[shut].high < t { shut += 1 }
            while open < symbols.count, symbols[open].low <= t { open += 1 }
            let a = shut * 2, b = min(states - 1, open * 2)
            firstState[t] = a
            guard b >= a else { return nil }
            var row = [UInt8](repeating: 0, count: b - a + 1)
            let at = (from + t) * kinds
            likely.withUnsafeBufferPointer { likely in
                before.withUnsafeBufferPointer { before in
                    symbols.withUnsafeBufferPointer { symbols in
                        now.withUnsafeMutableBufferPointer { now in
                            for s in a...b {
                                let n = s / 2, sounds = s & 1 == 1
                                var best: Float, way: UInt8 = 0
                                if t == 0 {
                                    best = s <= 1 ? 0 : never
                                } else {
                                    best = before[s]
                                    let off = sounds ? symbols[n].cost(at: t) : 0
                                    if s > 0, before[s - 1] - off > best { best = before[s - 1] - off; way = 1 }
                                    if sounds, s > 1, symbols[n].sound != symbols[n - 1].sound, before[s - 2] - off > best { best = before[s - 2] - off; way = 2 }
                                }
                                row[s - a] = way
                                let own = max(-14, likely[at + (sounds ? symbols[n].sound : WordSounds.nothing)])
                                now[s] = best <= never / 2 ? never : best + own - (sounds || n == 0 ? 0 : symbols[n - 1].silence)
                            }
                        }
                    }
                }
            }
            rows.append(row)
            // What can no longer be reached must not be stepped from.
            for s in max(0, a - 3)..<a { now[s] = never }
            swap(&before, &now)
            if t + 1 < steps { for s in max(0, a - 3)...min(states - 1, b + 3) { now[s] = never } }
        }
        var s = before[states - 1] >= before[states - 2] ? states - 1 : states - 2
        guard before[s] > never / 2 else { return nil }
        var firstStep = [Int](repeating: -1, count: symbols.count), lastStep = firstStep
        for t in Swift.stride(from: steps - 1, through: 0, by: -1) {
            if s & 1 == 1 {
                firstStep[s / 2] = t
                if lastStep[s / 2] < 0 { lastStep[s / 2] = t }
            }
            s -= Int(rows[t][s - firstState[t]])
        }
        guard !firstStep.contains(-1) else { return nil }
        return zip(firstStep, lastStep).map { $0...$1 }
    }

    // MARK: Whom to believe

    /// Whether a line is where it was heard, and not only somewhere near: the sounds fit well, or they fit a little and
    /// the line comes about when it should (`usual` is how much later than their times the well-heard ones come).
    static func isBelieved(_ line: Line, time: Double, usual: Double) -> Bool {
        if line.score > -4 { return true }
        return line.score > -6 && abs((line.starts.first ?? .infinity) - time - usual) < 0.6
    }

    /// Without what the network is always late by in the language of a line (`WordSounds.lateness`).
    public static func punctual(_ lines: [Int: Line], _ lateness: [Double]) -> [Int: Line] {
        lines.reduce(into: [:]) { out, entry in
            let late = lateness.indices.contains(entry.key) ? lateness[entry.key] : 0
            out[entry.key] = Line(starts: entry.value.starts.map { max(0, $0 - late) }, score: entry.value.score)
        }
    }

    /// The lines worth using when only a few were heard yet. Empty when hardly any fits.
    public static func believed(_ lines: [Int: Line], times: [Double]) -> [Int: Line] {
        let clear = lines.filter { $0.value.score > -4 }
        guard clear.count >= 3, clear.count * 8 >= lines.count else { return [:] }
        let moves = clear.compactMap { i, line in line.starts.first.map { $0 - times[i] } }.sorted()
        let usual = moves[moves.count / 2]
        return lines.filter { isBelieved($0.value, time: times[$0.key], usual: usual) }
    }
}

/// Brings sound to another rate, a stretch at a time, without what the new rate cannot hold.
struct Resampler {
    private static let phases = 64
    private let ratio: Double
    private let half: Int
    private let table: [Float]
    private var kept: [Float]
    /// Where in `kept` the next sample to make is.
    private var at: Double

    init(from: Double, to: Double) {
        ratio = from / to
        let widest = max(1, ratio)
        let half = Int((12 * widest).rounded(.up))
        let cut = min(1, 0.94 / widest)
        var table: [Float] = []
        table.reserveCapacity((Self.phases + 1) * half * 2)
        for phase in 0...Self.phases {
            var row = (0..<(half * 2)).map { i -> Double in
                let x = Double(i - half + 1) - Double(phase) / Double(Self.phases)
                let y = x * cut * Double.pi
                let wave = abs(y) < 1e-9 ? 1 : sin(y) / y
                let place = x / Double(half)
                return abs(place) >= 1 ? 0 : wave * (0.5 + 0.5 * cos(Double.pi * place))
            }
            let sum = row.reduce(0, +)
            row = row.map { $0 / sum }
            table += row.map(Float.init)
        }
        self.table = table
        self.half = half
        kept = [Float](repeating: 0, count: half - 1)
        at = Double(half - 1)
    }

    mutating func take(_ samples: [Float]) -> [Float] {
        kept += samples
        var out: [Float] = []
        out.reserveCapacity(Int(Double(samples.count) / ratio) + 2)
        let wide = half * 2
        while true {
            let whole = Int(at)
            guard whole + half < kept.count else { break }
            let row = Int(((at - Double(whole)) * Double(Self.phases)).rounded()) * wide
            var sum: Float = 0
            let first = whole - half + 1
            for i in 0..<wide { sum += kept[first + i] * table[row + i] }
            out.append(sum)
            at += ratio
        }
        let done = Int(at) - half + 1
        if done > 0 {
            kept.removeFirst(min(done, kept.count))
            at -= Double(done)
        }
        return out
    }
}
