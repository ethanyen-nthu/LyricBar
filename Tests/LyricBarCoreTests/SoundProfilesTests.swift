// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation
import XCTest
@testable import LyricBarCore

final class SoundProfilesTests: XCTestCase {
    private func loud() -> AudioEffectSettings {
        var s = AudioEffectSettings()
        s.bassOn = true
        s.bassAmount = 0.9
        return s
    }

    func testASoundIsSavedAndComesBackAsItWas() {
        var profiles = SoundProfiles()
        profiles.save(loud(), as: "  Music,   loud ")
        XCTAssertEqual(profiles.current?.name, "Music, loud")
        XCTAssertFalse(profiles.isChanged(loud()))
        let id = profiles.all[0].id
        profiles.save(SoundLook.cinema.settings, as: "Movies")
        XCTAssertEqual(profiles.current?.name, "Movies")
        XCTAssertEqual(profiles.pick(id), loud())
        XCTAssertEqual(profiles.currentID, id)
        XCTAssertNil(profiles.pick("gone"))
        XCTAssertEqual(profiles.currentID, id)
    }

    func testWhatIsMovedAboutCanBeSavedIntoIt() {
        var profiles = SoundProfiles()
        profiles.save(loud(), as: "Loud")
        var moved = loud()
        moved.wideOn = true
        XCTAssertTrue(profiles.isChanged(moved))
        profiles.update(with: moved)
        XCTAssertFalse(profiles.isChanged(moved))
        XCTAssertTrue(profiles.all[0].settings.wideOn)
        // Resting, and what the app fills in for the song and the speakers, is no change.
        moved.paused = true
        moved.onSmallSpeakers = true
        moved.harmonyScale = 3
        XCTAssertFalse(profiles.isChanged(moved))
        profiles.leave()
        XCTAssertFalse(profiles.isChanged(AudioEffectSettings()))
        profiles.update(with: AudioEffectSettings())
        XCTAssertTrue(profiles.all[0].settings.bassOn, "nothing is in use, so nothing may be overwritten")
    }

    func testNamesAreNeverEmptyOrTwice() {
        var profiles = SoundProfiles()
        XCTAssertNil(profiles.save(loud(), as: "   "))
        profiles.save(loud(), as: "Movies")
        profiles.save(loud(), as: "movies")
        profiles.save(loud(), as: "Movies")
        XCTAssertEqual(profiles.all.map(\.name), ["Movies", "movies 2", "Movies 3"])
        profiles.rename(profiles.all[0].id, to: "Movies")
        XCTAssertEqual(profiles.all[0].name, "Movies")
        profiles.rename(profiles.all[0].id, to: "")
        XCTAssertEqual(profiles.all[0].name, "Movies")
        profiles.rename(profiles.all[2].id, to: String(repeating: "a", count: 90))
        XCTAssertEqual(profiles.all[2].name.count, SoundProfiles.longestName)
    }

    func testRemovingCanBeUndone() throws {
        var profiles = SoundProfiles()
        for name in ["A", "B", "C"] { profiles.save(loud(), as: name) }
        let id = profiles.all[1].id
        _ = profiles.pick(id)
        let gone = try XCTUnwrap(profiles.remove(id))
        XCTAssertNil(profiles.current)
        XCTAssertEqual(profiles.all.map(\.name), ["A", "C"])
        profiles.put(back: gone.profile, at: gone.place)
        profiles.put(back: gone.profile, at: gone.place)
        XCTAssertEqual(profiles.all.map(\.name), ["A", "B", "C"])
    }

    func testTheyAreKeptInTheSettings() throws {
        var profiles = SoundProfiles()
        profiles.save(SoundLook.night.settings, as: "深夜")
        let back = try JSONDecoder().decode(SoundProfiles.self, from: JSONEncoder().encode(profiles))
        XCTAssertEqual(back, profiles)
        XCTAssertEqual(try JSONDecoder().decode(SoundProfiles.self, from: Data("{}".utf8)), SoundProfiles())
    }
}
