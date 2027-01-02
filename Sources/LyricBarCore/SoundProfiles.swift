// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// A sound somebody set up and named, such as "Movies" or "Music, loud".
public struct SoundProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var settings: AudioEffectSettings
}

/// The saved sounds, in the order they were saved, and the one that was picked last.
public struct SoundProfiles: Codable, Equatable, Sendable {
    public static let longestName = 40

    public private(set) var all: [SoundProfile] = []
    /// The one in use. It stays so while its settings are moved about, so that they can be saved into it or put back.
    public private(set) var currentID: String?

    public init() {}

    private enum CodingKeys: String, CodingKey { case all, currentID }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        all = try c.decodeIfPresent([SoundProfile].self, forKey: .all) ?? []
        currentID = try c.decodeIfPresent(String.self, forKey: .currentID)
    }

    public var current: SoundProfile? { currentID.flatMap { id in all.first { $0.id == id } } }

    /// Whether the sound in use was changed since it was picked. Whether all of it rests does not count.
    public func isChanged(_ settings: AudioEffectSettings) -> Bool {
        guard let current else { return false }
        return Self.kept(current.settings) != Self.kept(settings)
    }

    /// Keeps `settings` under a name and uses them from now on. Nil when the name is empty.
    @discardableResult
    public mutating func save(_ settings: AudioEffectSettings, as name: String) -> SoundProfile? {
        guard let name = free(name, for: nil) else { return nil }
        let new = SoundProfile(id: UUID().uuidString, name: name, settings: Self.kept(settings))
        all.append(new)
        currentID = new.id
        return new
    }

    /// Saves what was changed into the sound in use.
    public mutating func update(with settings: AudioEffectSettings) {
        guard let at = all.firstIndex(where: { $0.id == currentID }) else { return }
        all[at].settings = Self.kept(settings)
    }

    /// The settings to hear now that this one is picked.
    public mutating func pick(_ id: String) -> AudioEffectSettings? {
        guard let one = all.first(where: { $0.id == id }) else { return nil }
        currentID = id
        return Self.kept(one.settings)
    }

    /// Something else is heard now.
    public mutating func leave() { currentID = nil }

    public mutating func rename(_ id: String, to name: String) {
        guard let at = all.firstIndex(where: { $0.id == id }), let name = free(name, for: id) else { return }
        all[at].name = name
    }

    /// Takes it off the list; the sound itself goes on as it is. `put(back:at:)` undoes it.
    @discardableResult
    public mutating func remove(_ id: String) -> (profile: SoundProfile, place: Int)? {
        guard let at = all.firstIndex(where: { $0.id == id }) else { return nil }
        if currentID == id { currentID = nil }
        return (all.remove(at: at), at)
    }

    public mutating func put(back one: SoundProfile, at place: Int) {
        guard !all.contains(where: { $0.id == one.id }) else { return }
        all.insert(one, at: min(max(place, 0), all.count))
    }

    /// The name without spaces around it and not too long, with a number when another sound has it already.
    private func free(_ name: String, for id: String?) -> String? {
        let words = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let wanted = String(words.prefix(Self.longestName)).trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return nil }
        let taken = Set(all.filter { $0.id != id }.map { $0.name.lowercased() })
        var out = wanted, n = 2
        while taken.contains(out.lowercased()) {
            out = "\(wanted) \(n)"
            n += 1
        }
        return out
    }

    /// What a saved sound holds: every setting, heard, and nothing the app fills in for the song or the speakers of the moment.
    private static func kept(_ settings: AudioEffectSettings) -> AudioEffectSettings {
        var out = settings.clamped()
        out.paused = false
        out.harmonyScale = nil
        out.onSmallSpeakers = false
        return out
    }
}
