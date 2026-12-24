// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class KeyFinderTests: XCTestCase {
    /// A made-up song: four chords over and over, two seconds each, with a bass and a tune on top.
    /// Each chord is (steps above the home note, minor).
    private func song(tonic: Int, chords: [(Int, Bool)], tune: [Int], seconds: Double, rate: Double = 12_000, detune: Double = 0) -> [Float] {
        let count = Int(seconds * rate)
        var out = [Float](repeating: 0, count: count)
        func add(_ note: Double, _ from: Int, _ length: Int, _ loud: Double) {
            let f = 440 * pow(2, (note + detune - 69) / 12)
            for h in 1...4 {
                let step = 2 * Double.pi * f * Double(h) / rate
                let amplitude = loud / Double(h)
                for i in 0..<length where from + i < count {
                    out[from + i] += Float(amplitude * exp(-1.5 * Double(i) / rate) * sin(step * Double(i)))
                }
            }
        }
        let bar = Int(2 * rate)
        var at = 0
        var n = 0
        while at < count {
            let (steps, minor) = chords[n % chords.count]
            let root = Double(48 + tonic + steps)
            add(root - 12, at, bar, 0.12)
            for third in [0.0, minor ? 3 : 4, 7] { add(root + third, at, bar, 0.08) }
            for k in 0..<4 { add(Double(60 + tonic + tune[(n * 4 + k) % tune.count]), at + k * bar / 4, bar / 4, 0.1) }
            at += bar
            n += 1
        }
        return out
    }

    private let majorSong: [(Int, Bool)] = [(0, false), (7, false), (9, true), (5, false)]
    private let majorTune = [4, 7, 12, 11, 7, 11, 14, 12, 9, 12, 16, 12, 5, 9, 7, 2]
    private let minorSong: [(Int, Bool)] = [(0, true), (8, false), (5, true), (7, true)]
    private let minorTune = [0, 3, 7, 12, 8, 12, 15, 14, 5, 8, 12, 14, 7, 10, 14, 2]

    /// Feeds a song in one-second pieces, as the app does.
    private func find(_ sound: [Float], rate: Double = 12_000) -> KeyFinder {
        var finder = KeyFinder(sampleRate: rate)
        var at = 0
        while at < sound.count {
            let end = min(at + Int(rate), sound.count)
            finder.add(Array(sound[at..<end]))
            at = end
        }
        return finder
    }

    func testEveryMajorKeyIsFound() {
        for tonic in 0..<12 {
            let found = find(song(tonic: tonic, chords: majorSong, tune: majorTune, seconds: 17))
            XCTAssertEqual(found.key?.scale, tonic, MusicalKey.name(tonic))
        }
    }

    func testMinorKeysAreFoundWithTheirNotes() {
        for tonic in [0, 2, 9] {
            let found = find(song(tonic: tonic, chords: minorSong, tune: minorTune, seconds: 17))
            XCTAssertEqual(found.key?.scale, (tonic + 3) % 12, MusicalKey.name(tonic))
        }
    }

    func testARecordingTunedALittleOffAndTheUsualSampleRates() {
        XCTAssertEqual(find(song(tonic: 2, chords: majorSong, tune: majorTune, seconds: 17, detune: 0.25)).key?.scale, 2)
        XCTAssertEqual(find(song(tonic: 9, chords: majorSong, tune: majorTune, seconds: 17, detune: -0.25)).key?.scale, 9)
        XCTAssertEqual(find(song(tonic: 7, chords: majorSong, tune: majorTune, seconds: 17, rate: 48_000), rate: 48_000).key?.scale, 7)
        XCTAssertEqual(find(song(tonic: 5, chords: majorSong, tune: majorTune, seconds: 17, rate: 44_100), rate: 44_100).key?.scale, 5)
    }

    /// The same sound, features and network in `scripts/key-model` gave these numbers.
    func testItAgreesWithTheTraining() {
        for (tonic, expected) in [(0, 0.763), (5, 0.703), (11, 0.776)] {
            let found = find(song(tonic: tonic, chords: majorSong, tune: majorTune, seconds: 17))
            XCTAssertEqual(found.chances[tonic], expected, accuracy: 0.03, MusicalKey.name(tonic))
        }
        let minor = find(song(tonic: 9, chords: minorSong, tune: minorTune, seconds: 17))
        XCTAssertEqual(minor.chances[12 + 9], 0.738, accuracy: 0.03)
        XCTAssertEqual(minor.chances.reduce(0, +), 1, accuracy: 1e-6)
    }

    func testItAnswersWithinSeconds() {
        let sound = song(tonic: 4, chords: majorSong, tune: majorTune, seconds: 9)
        XCTAssertNil(find(Array(sound[0..<12_000])).key)
        let found = find(sound)
        XCTAssertNotNil(found.key)
        XCTAssertEqual(found.others.count, 3)
        XCTAssertFalse(found.others.contains { $0.scale == found.key?.scale })
    }

    func testAMashupThatChangesKeyIsFollowed() {
        let first = song(tonic: 0, chords: majorSong, tune: majorTune, seconds: 30)
        let second = song(tonic: 6, chords: majorSong, tune: majorTune, seconds: 40)
        XCTAssertEqual(find(first).key?.scale, 0)
        XCTAssertEqual(find(first + second).key?.scale, 6)
    }

    func testAKeyFromTheLastTimeIsTheAnswerAtOnceUnlessItIsPlainlyWrong() {
        let sound = song(tonic: 2, chords: majorSong, tune: majorTune, seconds: 30)
        for (hint, end) in [(2, 2), (8, 2)] {
            var finder = KeyFinder(sampleRate: 12_000, hint: SongKey(tonic: hint, minor: false, heardBy: KeyFinder.version))
            XCTAssertEqual(finder.key?.scale, hint)
            var at = 0
            while at < sound.count {
                finder.add(Array(sound[at..<min(at + 6_000, sound.count)]))
                at += 6_000
            }
            XCTAssertEqual(finder.key?.scale, end)
        }
    }

    func testTheSizeOfThePiecesDoesNotMatter() {
        let sound = song(tonic: 7, chords: majorSong, tune: majorTune, seconds: 6, rate: 48_000)
        var whole = KeyFinder(sampleRate: 48_000)
        whole.add(sound)
        var pieces = KeyFinder(sampleRate: 48_000)
        var at = 0
        var size = 1
        while at < sound.count {
            let end = min(at + size, sound.count)
            pieces.add(Array(sound[at..<end]))
            at = end
            size = size % 977 * 3 + 5
        }
        XCTAssertEqual(whole.seconds, pieces.seconds)
        for i in 0..<24 { XCTAssertEqual(whole.chances[i], pieces.chances[i], accuracy: 1e-4) }
    }

    func testSilenceSaysNothing() {
        let quiet = find([Float](repeating: 0, count: 40 * 12_000))
        XCTAssertNil(quiet.key)
        XCTAssertEqual(quiet.seconds, 0)
    }

    func testKeysFoundByTheOldListeningAreNotBelieved() throws {
        let old = try JSONDecoder().decode(SongKey.self, from: Data(#"{"tonic":11,"minor":true,"byHand":false}"#.utf8))
        XCTAssertFalse(old.isTrusted)
        XCTAssertTrue(SongKey(tonic: 11, minor: true, byHand: true).isTrusted)
        XCTAssertTrue(SongKey(tonic: 11, minor: true, heardBy: KeyFinder.version).isTrusted)
    }

    func testMovingASongToAKey() {
        // E major to D major: down two. A minor has C major's notes, so D major is up two, and it stays minor.
        XCTAssertEqual(SongKey(tonic: 4, minor: false).semitones(toMajor: 2), -2)
        let aMinor = SongKey(tonic: 9, minor: true)
        XCTAssertEqual(aMinor.scale, 0)
        XCTAssertEqual(aMinor.semitones(toMajor: 2), 2)
        XCTAssertEqual(aMinor.shifted(by: 2), SongKey(tonic: 11, minor: true))
        for tonic in 0..<12 {
            for minor in [false, true] {
                for target in 0..<12 {
                    let key = SongKey(tonic: tonic, minor: minor)
                    let move = key.semitones(toMajor: target)
                    XCTAssertLessThanOrEqual(abs(move), 6)
                    XCTAssertEqual(key.shifted(by: move).scale, target)
                }
            }
        }
    }

    func testTheSettingsForAKey() throws {
        var s = AudioEffectSettings()
        s.pitchOn = true
        s.pitchToKey = true
        s.pitchKey = 2
        let ready = s.resolvingPitch(to: -2)
        XCTAssertFalse(ready.pitchToKey)
        XCTAssertEqual(ready.pitchSemitones, -2)
        XCTAssertTrue(ready.isOn)
        XCTAssertEqual(try JSONDecoder().decode(AudioEffectSettings.self, from: JSONEncoder().encode(s)), s)
        s.pitchKey = 40
        XCTAssertEqual(s.clamped().pitchKey, 11)
    }
}
