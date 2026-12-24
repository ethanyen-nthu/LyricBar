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
    private let minorTune = [0, 3, 7, 12, 8, 12, 15, 12, 5, 8, 12, 8, 7, 10, 7, 2]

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
        // Less clear than the major song: these take the full half minute.
        for tonic in [0, 2, 9] {
            let found = find(song(tonic: tonic, chords: minorSong, tune: minorTune, seconds: 33))
            XCTAssertEqual(found.key?.scale, (tonic + 3) % 12, MusicalKey.name(tonic))
        }
    }

    func testARecordingTunedALittleOffAndTheUsualSampleRates() {
        XCTAssertEqual(find(song(tonic: 2, chords: majorSong, tune: majorTune, seconds: 17, detune: 0.25)).key?.scale, 2)
        XCTAssertEqual(find(song(tonic: 9, chords: majorSong, tune: majorTune, seconds: 17, detune: -0.25)).key?.scale, 9)
        XCTAssertEqual(find(song(tonic: 7, chords: majorSong, tune: majorTune, seconds: 17, rate: 48_000), rate: 48_000).key?.scale, 7)
        XCTAssertEqual(find(song(tonic: 5, chords: majorSong, tune: majorTune, seconds: 17, rate: 44_100), rate: 44_100).key?.scale, 5)
    }

    func testItWaitsForEnoughMusicAndStopsAfterAMinute() {
        let sound = song(tonic: 4, chords: majorSong, tune: majorTune, seconds: 66)
        XCTAssertNil(find(Array(sound[0..<(6 * 12_000)])).key)
        let half = find(Array(sound[0..<(32 * 12_000)]))
        XCTAssertNotNil(half.key)
        XCTAssertFalse(half.isDone)
        XCTAssertTrue(find(sound).isDone)
    }

    func testSilenceSaysNothing() {
        let quiet = find([Float](repeating: 0, count: 40 * 12_000))
        XCTAssertNil(quiet.key)
        XCTAssertEqual(quiet.seconds, 0)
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
