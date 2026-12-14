// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The parts of a screen LyricBar draws that a person can move.
public enum StagePart: String, Codable, CaseIterable, Sendable {
    case lyrics, cover, info, times, clock, bars
}

/// How far one part has been moved from where its look puts it, and how big it is. The distances
/// are fractions of the screen's width and height, so a layout set on one display looks the same
/// on another. The default, no move and the usual size, leaves the look as it was designed.
public struct StageOffset: Codable, Equatable, Sendable {
    public var dx: Double
    public var dy: Double
    public var scale: Double

    public static let still = StageOffset(dx: 0, dy: 0, scale: 1)
    /// A part can be taken this far from where it started, in screen widths or heights, so it
    /// can reach the far side of the screen but never be lost beyond it.
    public static let reach = 0.62
    public static let scaleRange = 0.5...2.0

    public init(dx: Double = 0, dy: Double = 0, scale: Double = 1) {
        self.dx = dx
        self.dy = dy
        self.scale = scale
    }

    private enum CodingKeys: String, CodingKey { case dx, dy, scale }

    /// A setting written by another version, with a number missing, still reads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dx = try c.decodeIfPresent(Double.self, forKey: .dx) ?? 0
        dy = try c.decodeIfPresent(Double.self, forKey: .dy) ?? 0
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1
    }

    public var isStill: Bool { self == .still }

    /// The same offset, held inside what is allowed (and a damaged setting made harmless).
    public func clamped() -> StageOffset {
        func clean(_ v: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            v.isFinite ? min(max(v, range.lowerBound), range.upperBound) : fallback
        }
        return StageOffset(
            dx: clean(dx, -Self.reach...Self.reach, 0),
            dy: clean(dy, -Self.reach...Self.reach, 0),
            scale: clean(scale, Self.scaleRange, 1)
        )
    }
}

/// Where each movable part of the full-screen lyrics is.
public struct StageLayout: Codable, Equatable, Sendable {
    public var lyrics = StageOffset.still
    public var cover = StageOffset.still
    public var info = StageOffset.still
    public var times = StageOffset.still
    public var clock = StageOffset.still
    public var bars = StageOffset.still

    public init() {}

    private enum CodingKeys: String, CodingKey { case lyrics, cover, info, times, clock, bars }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lyrics = try c.decodeIfPresent(StageOffset.self, forKey: .lyrics) ?? .still
        cover = try c.decodeIfPresent(StageOffset.self, forKey: .cover) ?? .still
        info = try c.decodeIfPresent(StageOffset.self, forKey: .info) ?? .still
        times = try c.decodeIfPresent(StageOffset.self, forKey: .times) ?? .still
        clock = try c.decodeIfPresent(StageOffset.self, forKey: .clock) ?? .still
        bars = try c.decodeIfPresent(StageOffset.self, forKey: .bars) ?? .still
    }

    public subscript(part: StagePart) -> StageOffset {
        get {
            switch part {
            case .lyrics: return lyrics
            case .cover: return cover
            case .info: return info
            case .times: return times
            case .clock: return clock
            case .bars: return bars
            }
        }
        set {
            let value = newValue.clamped()
            switch part {
            case .lyrics: lyrics = value
            case .cover: cover = value
            case .info: info = value
            case .times: times = value
            case .clock: clock = value
            case .bars: bars = value
            }
        }
    }

    public var isDefault: Bool { StagePart.allCases.allSatisfy { self[$0].isStill } }

    /// This layout with one part dragged by a fraction of the screen's width and height from where
    /// it was when the drag began.
    public func moved(_ part: StagePart, dx: Double, dy: Double) -> StageLayout {
        var out = self
        var offset = self[part]
        offset.dx += dx
        offset.dy += dy
        out[part] = offset
        return out
    }

    /// A damaged or hand-edited setting is made harmless.
    public func clamped() -> StageLayout {
        var out = self
        for part in StagePart.allCases { out[part] = self[part] }
        return out
    }

    /// Whether two parts that are both on screen now sit on top of each other: a person who has
    /// dragged the lyrics over the cover should be able to see why.
    public static func overlap(_ a: (x: Double, y: Double, w: Double, h: Double), _ b: (x: Double, y: Double, w: Double, h: Double)) -> Bool {
        abs(a.x - b.x) * 2 < a.w + b.w && abs(a.y - b.y) * 2 < a.h + b.h
    }
}
